defmodule Ehos.Credentials do
  @moduledoc """
  Issues credentials, and checks the ones presented to EHOS's own API (D-24, D-33).

  A credential is a JWT signed with Ed25519 (`alg: "Ed25519"`, RFC 9864) by the current key of
  `Ehos.Credentials.Keys`, whose RFC 7638 thumbprint is its `kid`. Its claims:

  - `iss`, EHOS's public URL, and `sub`, the principal's id;
  - `aud`, exactly one: `<application>/<environment>`, `ehos` for a call to EHOS's own API, or
    the `mcp` role's address of one environment, `https://mcp.<host>/` or
    `https://mcp.<host>/<environment>`, for an assistant token (D-214, D-215);
  - `iat`, `exp` ten minutes later, and `jti`;
  - `cap`, the capabilities that the roles bound to `sub` grant for `aud`, sorted. An `ehos`
    credential only proves who is calling: EHOS authorizes each call against its database,
    so its `cap` is empty.
  - `client_id`, the client it was issued to: `console` for the console's Credentials page, and
    the sign-in client for one issued through sign-in, which also carries `scope`, the scopes the
    sign-in was granted. `scope` says what userinfo may answer of the person, and grants
    nothing: what a caller may do is `cap`, never `scope`.
  - through an assistant's sign-in only, the assistant token: the `mcp` role's audience, an empty
    `cap`, `client_id`, `scope`, the scopes the person consented to, `ehos_sign_in`, the
    sign-in it was issued through (D-214), and `ehos_environment_id`, the environment of its
    address (D-215).
  - through the `mcp` role's exchange only, `client_id`, the assistant's client, and `act`,
    `{"sub": "mcp"}`, the role that presented the assistant token. It lives ten minutes at most,
    never past the assistant token, and its `cap` is a part of what the person's roles grant
    (D-214).
  - through a person's exchange only, `act`, `{"sub": <workload>}`, the workload that
    presented the person's credential (RFC 8693 §4.1), and `client_id`, its client. It lives a
    minute at most, never past the credential exchanged, and EHOS's API admits it only on the
    routes that grant a role under a rule.

  It issues for the signed-in person (`issue/2`), for a person through a sign-in client
  (`issue_for_client/4`) or an assistant's (`issue_for_assistant/5`), for a workload
  (`issue_for_workload/2`), for a deployment identity (`issue_for_deployment_identity/5`), for a
  person through a workload (`issue_for_grant/4`) and through the `mcp` role (`issue_for_mcp/5`);
  an agent holds no credential. `issue/2`, `issue_for_client/4` and `issue_for_workload/2` record
  their decision in the audit record; the exchanges that call `issue_for_deployment_identity/5` and
  `issue_for_grant/4` record theirs. `issue/2` and `issue_for_client/4` refuse a credential for an
  application × environment where no role bound to the person grants a capability (FM-16).
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Console,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.RoleBindings,
      Ehos.Workloads
    ],
    exports: [Keys]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Clock
  alias Ehos.Credentials.{Keys, Settings}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.Workloads.Workload

  @lifetime_seconds 600
  # D-112: a credential exchanged for a person is used at once, in the request that asked for it.
  @grant_lifetime_seconds 60
  @schema "ehos.issuer/v1"
  # RFC 9864's fully specified name, which deprecates the polymorphic `EdDSA`.
  @alg "Ed25519"
  @ehos "ehos"
  # D-214, step 8 of assistants-through-mcp.md (#2158): the client the console's credentials name,
  # so the application's record tells them from its own pages', `ehosctl`'s and an assistant's.
  @console_client "console"
  # D-214: the claim of an assistant token naming its sign-in, and the actor of the role's exchange.
  @sign_in_claim "ehos_sign_in"
  @mcp_actor "mcp"
  # D-EI: the system credential of one read of a view through the `ei` role, and what it grants.
  @ei_actor "ei"
  @ei_read_lifetime_seconds 60
  @ei_read_capability "ehos_export"
  # D-215: the claim of an assistant token naming its environment by id, and the environment at the
  # root of the role's addresses. One address of the role: `https://`, its host, and the root or one
  # path segment, compared without regard to the case of the scheme and the host.
  @environment_claim "ehos_environment_id"
  @production "production"
  @assistant_address ~r/\Ahttps:\/\/([^\/?#]*)(\/[^\/?#]*|)\z/i
  @environment_name ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/

  @typedoc """
  What a credential is asked for: EHOS's own API, or one application in one environment, by the
  ids the console hands over, which may name nothing.
  """
  @type audience :: :ehos | {:application, String.t(), String.t()}

  @typedoc "An issued credential, with what the console shows beside it."
  @type issued :: %{
          token: String.t(),
          audience: String.t(),
          capabilities: [String.t()],
          described: %{String.t() => Applications.described()},
          jti: String.t(),
          expires_at: DateTime.t()
        }

  @typedoc "A credential exchanged for a person (D-112, D-214), with how long it lives, in seconds."
  @type grant_issued :: %{
          token: String.t(),
          audience: String.t(),
          capabilities: [String.t()],
          described: map(),
          jti: String.t(),
          expires_at: DateTime.t(),
          lifetime: integer()
        }

  @typedoc "Why a credential is not issued."
  @type refusal :: :forbidden | :unknown_audience | :no_capability | :missing_capability

  @typedoc "Why a credential is not accepted."
  @type invalid ::
          :malformed | :unknown_key | :bad_signature | :wrong_issuer | :wrong_audience | :expired

  @doc "The audience of a credential for EHOS's own API (D-33)."
  @spec ehos_audience() :: String.t()
  def ehos_audience, do: @ehos

  @doc """
  The root of the `mcp` role's addresses, `https://mcp.<host>/`, on the console's host, as the data
  gateway answers at `data.<host>` (D-179): the address of production (D-215,
  `assistant_address/1`). No application and no route of EHOS's API accepts an audience of the
  role's.
  """
  @spec assistant_root() :: String.t()
  def assistant_root do
    %URI{host: host} = URI.parse(issuer())
    "https://mcp.#{host}/"
  end

  @doc """
  The address of `environment` on the `mcp` role (D-215), an assistant token's audience: the root,
  `https://mcp.<host>/`, for the environment named `production` while its type is production, and
  `https://mcp.<host>/<environment>` for any other.
  """
  @spec assistant_address(Environment.t()) :: String.t()
  def assistant_address(%Environment{name: @production, type: :production}), do: assistant_root()
  def assistant_address(%Environment{name: name}), do: assistant_root() <> name

  @doc """
  The environment `address` names on the `mcp` role (D-215), among those not removed, with the
  address in its one form, or `:error`.

  The scheme and the host are compared without regard to case, and the root is taken with or
  without its trailing slash: the environment named `production` while its type is production, and
  no environment otherwise. Any other address is one path segment that is an environment's name,
  with no trailing slash, and the environment's own address: the root's environment is not also at
  `/production`. An address with a port, a query, a fragment, user information, percent-encoding or
  another path names no environment.
  """
  @spec assistant_environment(term()) :: {:ok, String.t(), Environment.t()} | :error
  def assistant_environment(address) do
    with {:ok, target} <- assistant_target(address), do: assistant_environment_at(target)
  end

  @doc """
  What `address` names on the `mcp` role, read without the database (D-215): `:root`, or
  `{:name, name}` for an environment's name, or `:error` for an address in none of the forms
  `assistant_environment/1` takes. Addresses that differ only in the case of the host name the
  same target.
  """
  @spec assistant_target(term()) :: {:ok, :root | {:name, String.t()}} | :error
  def assistant_target(address) when is_binary(address) do
    # ASCII alone: a Unicode lowercasing would take the Kelvin sign for `k`.
    with false <- String.contains?(address, "%"),
         [_whole, authority, path] <- Regex.run(@assistant_address, address),
         true <- String.downcase(authority, :ascii) == "mcp." <> URI.parse(issuer()).host do
      named_by(path)
    else
      _another -> :error
    end
  end

  def assistant_target(_address), do: :error

  @doc """
  The environment that `target`, from `assistant_target/1`, names among those not removed, with
  its address in its one form, or `:error`.
  """
  @spec assistant_environment_at(:root | {:name, String.t()}) ::
          {:ok, String.t(), Environment.t()} | :error
  def assistant_environment_at(target) do
    with %Environment{} = environment <- environment_at(target),
         canonical = assistant_address(environment),
         true <- canonical == written_as(target) do
      {:ok, canonical, environment}
    else
      _none -> :error
    end
  end

  defp named_by(path) when path in ["", "/"], do: {:ok, :root}

  defp named_by("/" <> name) do
    if name =~ @environment_name and byte_size(name) <= Environment.max_name_length(),
      do: {:ok, {:name, name}},
      else: :error
  end

  defp named_by(_path), do: :error

  defp environment_at(:root) do
    case Environments.get_environment_by_name(@production) do
      %Environment{type: :production} = environment -> environment
      _none -> nil
    end
  end

  defp environment_at({:name, name}), do: Environments.get_environment_by_name(name)

  defp written_as(:root), do: assistant_root()
  defp written_as({:name, name}), do: assistant_root() <> name

  @doc """
  Verifies `token` as an assistant token (D-214, D-215): for the address it names as its audience,
  which must be one of the `mcp` role's addresses in its one form, and naming the environment's id
  in `ehos_environment_id`. Its claims, or why it is not one. Whether that environment still
  exists with that id is the caller's to ask (`assistant_environment/1`).
  """
  @spec verify_assistant(String.t(), Keys.t()) :: {:ok, map()} | {:error, invalid()}
  def verify_assistant(token, keys \\ Keys.get()) when is_binary(token) do
    with {:ok, %{"aud" => audience}} when is_binary(audience) <- peek(token),
         true <- String.starts_with?(audience, assistant_root()) || {:error, :wrong_audience},
         {:ok, claims} <- verify(token, audience, keys),
         true <- is_binary(claims[@environment_claim]) || {:error, :malformed} do
      {:ok, claims}
    else
      {:error, reason} -> {:error, reason}
      _no_audience -> {:error, :malformed}
    end
  end

  defp peek(token) do
    case Joken.peek_claims(token) do
      {:ok, claims} -> {:ok, claims}
      {:error, _reason} -> {:error, :malformed}
    end
  end

  @doc "How long a credential lives, in seconds: ten minutes (D-33)."
  @spec lifetime_seconds() :: pos_integer()
  def lifetime_seconds, do: @lifetime_seconds

  @doc "The issuer every credential names, EHOS's public URL."
  @spec issuer() :: String.t()
  def issuer, do: Ehos.Console.url()

  @doc """
  The longest credential EHOS says it issues, in seconds, as `/.well-known/ehos-issuer` publishes
  it (D-44): `config :ehos, Ehos.Credentials, max_lifetime: seconds`, in `config/config.exs`. It is
  a value of its own so that a change of lifetime can be choreographed: a longer maximum is
  published before longer credentials are issued, and a shorter one only after the longer ones
  have expired.
  """
  @spec max_lifetime_seconds() :: pos_integer()
  def max_lifetime_seconds, do: Settings.current().max_lifetime()

  @doc """
  `:ok` when the published maximum covers the lifetime EHOS issues, or why it does not. The
  governance plane does not start otherwise (D-44): an application that read the maximum would
  refuse every credential EHOS issued.
  """
  @spec check_lifetime(pos_integer(), term()) :: :ok | {:error, String.t()}
  def check_lifetime(issued \\ @lifetime_seconds, published)

  def check_lifetime(issued, published) when is_integer(published) and published >= issued,
    do: :ok

  def check_lifetime(issued, published) do
    {:error,
     "credentials are issued for #{issued} seconds, but the longest published in " <>
       "/.well-known/ehos-issuer is #{inspect(published)} (D-44): publish a maximum of at " <>
       "least #{issued}"}
  end

  @doc """
  `:ok` when `issuer` is an HTTPS address, or a plain HTTP one on `localhost`, `127.0.0.1` or `::1`,
  of a scheme, a host and a port alone, or why it is not (#118). The governance plane does not
  start otherwise: `/.well-known/ehos-issuer` (D-44) and `/.well-known/openid-configuration` (D-64)
  would publish it with its `jwks_uri`, and a verifier laxer than `ehos_contract_auth`, which
  fetches keys over HTTPS but on those hosts, would take the keys and the lifetime bound over plain
  HTTP.

  The host is a lowercase DNS name, an IPv4 address in its one dotted form (not `127.1` or
  `0x7f000001`, which a browser reads as another) or `::1`, the port within 1 to 65535, and the
  address must read back as it was written, its scheme's own port aside: no user, path, query or fragment, which RFC 8414 §2 forbids an issuer, and nothing
  that parsers read differently, such as `http://evil.example\\@localhost`, whose host a browser
  takes to be `evil.example`.
  """
  @spec check_issuer(term()) :: :ok | {:error, String.t()}
  def check_issuer(issuer) when is_binary(issuer) do
    with {:ok, %URI{userinfo: nil, path: nil, query: nil, fragment: nil} = uri} <- URI.new(issuer),
         true <- uri.port in 1..65_535 and issuer in written(uri),
         true <- served?(uri.scheme, uri.host) do
      :ok
    else
      _refused -> refuse_issuer(issuer)
    end
  end

  def check_issuer(issuer), do: refuse_issuer(issuer)

  @loopback ["localhost", "127.0.0.1", "::1"]
  @dns_name ~r/\A[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\z/

  defp served?("https", host) when is_binary(host),
    do: host == "::1" or (host =~ @dns_name and (not numeric?(host) or dotted_quad?(host)))

  defp served?("http", host), do: host in @loopback
  defp served?(_scheme, _host), do: false

  # What the start's log may say of a refused issuer: its scheme, host and port, and never the rest,
  # a user, a path, a query or a fragment, any of which can hold a password or a token.
  defp shown(issuer) when is_binary(issuer) do
    case URI.parse(issuer) do
      %URI{scheme: scheme, host: host, port: port} = uri
      when is_binary(scheme) and is_binary(host) and host != "" ->
        bare = URI.to_string(%URI{scheme: scheme, host: host, port: port})

        rest? =
          Enum.any?([uri.userinfo, uri.path, uri.query, uri.fragment], &(&1 not in [nil, ""]))

        inspect(bare) <> if(rest?, do: " with more, not shown", else: "")

      _not_an_address ->
        "not an address"
    end
  end

  defp shown(nil), do: "not set"
  defp shown(_other), do: "not an address"

  # How the address reads back: as URI.to_string/1 writes it, or with its scheme's own port
  # written out, as config/dev.exs writes PORT=80.
  defp written(uri) do
    canonical = URI.to_string(uri)
    [canonical, canonical <> ":#{uri.port}"]
  end

  # A host a browser reads as an IPv4 address (WHATWG URL): its last label is a number.
  defp numeric?(host),
    do: host |> String.split(".") |> List.last() =~ ~r/\A(0x[0-9a-f]*|[0-9]+)\z/

  defp dotted_quad?(host) do
    case :inet.parse_ipv4strict_address(String.to_charlist(host)) do
      {:ok, address} -> to_string(:inet.ntoa(address)) == host
      {:error, _not} -> false
    end
  end

  defp refuse_issuer(issuer) do
    {:error,
     "the credentials' issuer is #{shown(issuer)}: it must be https://<host>[:port], or " <>
       "http:// on localhost, 127.0.0.1 or ::1 alone (governance.host and governance.url in " <>
       "the chart)"}
  end

  @doc """
  What both of EHOS's discovery documents say about where credentials come from: `issuer` and
  `jwks_uri`, from this one function, so that `/.well-known/ehos-issuer` (D-44) and
  `/.well-known/openid-configuration` (D-64) cannot disagree.
  """
  @spec published() :: %{String.t() => String.t()}
  def published do
    issuer = issuer()
    %{"issuer" => issuer, "jwks_uri" => issuer <> "/.well-known/jwks.json"}
  end

  @doc """
  The issuer document, for `GET /.well-known/ehos-issuer` (D-44): where the keys are, the format
  credentials have, and the longest one EHOS issues, for applications to bound a credential's
  lifetime by.
  """
  @spec issuer_document() :: %{String.t() => String.t() | pos_integer()}
  def issuer_document do
    Map.merge(published(), %{
      "schema" => @schema,
      "credential_signing_alg" => @alg,
      "credential_max_lifetime" => max_lifetime_seconds()
    })
  end

  ## Issuing

  @doc """
  Issues a credential for the signed-in person, for `audience`, and records the decision: the
  console's Credentials page's, so it names the client `console` as `client_id`.

  An application credential carries the union of what the version in force grants the roles bound
  to the person in that application × environment (D-31). Where that is nothing, it is refused
  with `:no_capability`, and the record names the roles that were considered, a role the version
  in force no longer has among them.
  """
  @spec issue(Scope.t() | nil, audience()) :: {:ok, issued()} | {:error, refusal()}
  def issue(scope, audience) do
    Audit.decide(scope, "credential.issue", entry(audience), fn ->
      # D-47: before the person and their bindings are read, as sign-in decides (#553).
      :ok = Authority.lock_bindings(:shared)

      with {:ok, person} <- still_signed_in(scope),
           :ok <- console(person),
           {:ok, target} <- target(audience) do
        issue_decided(person, target, %{"client_id" => @console_client})
      end
    end)
  end

  @doc """
  Whether a credential for `audience`, `<application>/<environment>` by their names, would be
  issued to `person`, with nothing recorded: they are not disabled, and a role bound to them there
  grants a capability in the version in force. Sign-in decides with it, or with `capable_at?/2` for
  an audience it has already resolved, who may sign in, before anything is issued (D-64, D-66).
  For `"ehos"`, EHOS's API, it is whether they are not disabled and may open the console
  (D-89, D-131).
  """
  @spec capable?(Person.t(), String.t()) :: boolean()
  # EHOS's API, `"ehos"`: a credential for it carries no capability and is issued to anyone not
  # disabled who may open the console (D-131); what a call may do is decided at the call (D-33).
  # The console's Credentials page and the terminal (D-89) ask for it. A caller passing an audience
  # someone else chose must not pass this one.
  def capable?(%Person{disabled_at: nil} = person, @ehos), do: Ehos.Authority.console?(person)

  def capable?(%Person{disabled_at: nil} = person, audience) when is_binary(audience) do
    case audience_target(audience) do
      {:ok, target} -> capable_at?(person, target)
      :error -> false
    end
  end

  def capable?(_person, _audience), do: false

  @doc """
  `capable?/2` for an audience already resolved with `audience_target/1`, so that a decision that
  needs it more than once looks it up by its names once (#121).
  """
  @spec capable_at?(Person.t(), {Application.t(), Environment.t()}) :: boolean()
  def capable_at?(
        %Person{disabled_at: nil} = person,
        {%Application{} = application, %Environment{} = environment}
      ),
      do: person |> capabilities(application, environment) |> Enum.any?()

  def capable_at?(_person, _target), do: false

  @doc """
  The application and the environment `audience`, `<application>/<environment>`, names by their
  names, if both exist.
  """
  @spec audience_target(String.t()) :: {:ok, {Application.t(), Environment.t()}} | :error
  def audience_target(audience) when is_binary(audience) do
    with {:error, :unknown_audience} <- target_by_name(audience), do: :error
  end

  @doc """
  The scope of an application × environment resolved with `audience_target/1`, as the audit record
  keeps it.
  """
  @spec audience_scope({Application.t(), Environment.t()}) ::
          {:application, Ecto.UUID.t(), Ecto.UUID.t()}
  def audience_scope({%Application{} = application, %Environment{} = environment}),
    do: {:application, application.id, environment.id}

  # A sign-in's audience by name: EHOS's API (D-89), or an application × environment.
  defp target_named(@ehos), do: {:ok, :ehos}
  defp target_named(audience), do: target_by_name(audience)

  defp target_by_name(audience) do
    with [application_name, environment_name] <- String.split(audience, "/"),
         %Application{} = application <- Repo.get_by(Application, name: application_name),
         %Environment{} = environment <-
           Repo.one(from e in Environments.current(), where: e.name == ^environment_name) do
      {:ok, {application, environment}}
    else
      _ -> {:error, :unknown_audience}
    end
  end

  @doc """
  Issues a credential through sign-in (D-64): for `person`, for `audience`,
  `<application>/<environment>` by their names, naming `client_id`, the client it was issued to,
  in a claim of its own (RFC 9068 §2.2), and the scopes the sign-in was granted as `scope` (RFC
  9068 §2.2.3), which says what userinfo may answer and nothing of who the person is (D-80). The
  same decision as `issue/2`, recorded the same way, as a call by that client.

  Called inside a transaction, it must not be refused there: a refusal's row would roll back with
  that transaction. Decide `capable?/2` first, under `Ehos.Authority.lock_bindings(:shared)`.
  """
  @spec issue_for_client(Person.t(), String.t(), String.t(), [String.t()]) ::
          {:ok, issued()} | {:error, refusal()}
  def issue_for_client(%Person{} = person, audience, client_id, scopes) do
    scope = Scope.api(person)

    # D-80: the row says which scopes a client was given, and so whether it learnt an email or a
    # name; it holds neither.
    details = %{"client_id" => client_id, "scope" => Enum.join(scopes, " ")}

    Audit.decide(scope, "credential.issue", [details: details], fn ->
      with {:ok, person} <- signed_in(scope),
           {:ok, target} <- target_named(audience) do
        issue_decided(person, target, %{
          "client_id" => client_id,
          "scope" => Enum.join(scopes, " ")
        })
      end
    end)
  end

  @doc """
  Issues an assistant token through an assistant's sign-in (D-214, D-215): D-33's format, ten
  minutes, for `address`, the `mcp` role's address of `environment` the sign-in was consented for,
  its subject `person`, an empty `cap`, `client_id`, the assistant's client, `scope`, the scopes the
  person consented to, `ehos_sign_in`, `sign_in`, the refresh family the sign-in keeps, and
  `ehos_environment_id`, the environment's id. It carries no authority: the role's exchange decides
  what the person holds, while that sign-in and that environment live. Recorded as
  `issue_for_client/4` records its credential.

  Called inside a transaction, as `issue_for_client/4` is: decide first, under
  `Ehos.Authority.lock_bindings(:shared)`, that the person may sign the assistant in.
  """
  @spec issue_for_assistant(
          Person.t(),
          String.t(),
          [String.t()],
          String.t(),
          {String.t(), Environment.t()}
        ) :: {:ok, issued()} | {:error, refusal()}
  def issue_for_assistant(
        %Person{} = person,
        client_id,
        scopes,
        sign_in,
        {address, %Environment{} = environment}
      )
      when is_binary(sign_in) and is_binary(address) do
    scope = Scope.api(person)
    details = %{"client_id" => client_id, "scope" => Enum.join(scopes, " ")}

    claims =
      Map.merge(details, %{@sign_in_claim => sign_in, @environment_claim => environment.id})

    Audit.decide(scope, "credential.issue", [details: details], fn ->
      with {:ok, person} <- signed_in(scope) do
        issued = sign(person, address, [], claims)
        {:ok, issued, subject_id: person.id, details: details(issued)}
      end
    end)
  end

  @doc """
  Issues the credential of an application's workload for EHOS's own API, taken with the client
  credentials grant by `client_id` (D-81): D-33's for the audience `ehos`, ten minutes, its subject
  the workload's principal, an empty `cap` and the `client_id`. It carries no authority: what the
  workload may read is decided at each call, by its agreement. Recorded as the workload's, in its
  application's and environment's scope.
  """
  @spec issue_for_workload(Workload.t(), String.t()) :: {:ok, issued()} | {:error, term()}
  def issue_for_workload(%Workload{} = workload, client_id) do
    entry = [
      scope: {:application, workload.application_id, workload.environment_id},
      subject_id: workload.id,
      details: %{"audience" => @ehos, "client_id" => client_id}
    ]

    Audit.decide(Scope.workload(workload), "credential.issue", entry, fn ->
      issued = sign(workload, @ehos, [], %{"client_id" => client_id})
      {:ok, issued, details: details(issued)}
    end)
  end

  @doc """
  Issues the credential of a recipient of the `ei` role, taken with the client credentials grant
  by `client_id`, `recipient:<id>`, with its key `key_id` (D-EI): D-33's for the audience
  `address`, the `ei` role's, ten minutes, its subject the recipient's principal, an empty `cap`,
  the `client_id`, and `ehos_key`, the key it signed with, which every read checks is still live.
  It carries no authority: the recipient reads what the export documents in force export, and the
  domain feeds of the applications that export.
  Recorded as the recipient's.
  """
  @spec issue_for_recipient(%{id: Ecto.UUID.t()}, String.t(), String.t(), String.t()) ::
          {:ok, issued()} | {:error, term()}
  def issue_for_recipient(%{id: id} = recipient, client_id, key_id, address)
      when is_binary(id) and is_binary(client_id) and is_binary(key_id) and is_binary(address) do
    entry = [
      subject_id: id,
      details: %{"audience" => address, "client_id" => client_id, "kid" => key_id}
    ]

    Audit.decide(Scope.recipient(recipient), "credential.issue", entry, fn ->
      issued = sign(recipient, address, [], %{"client_id" => client_id, "ehos_key" => key_id})
      {:ok, issued, details: Map.put(details(issued), "kid", key_id)}
    end)
  end

  @doc """
  Issues the system credential of one read of a page by the recipient `recipient`, through the
  `ei` role (D-EI): for the audience `<application>/<environment>`, by their names, its `cap`
  `["ehos_export"]`, its `scp` the export of `views` alone, the view read and, for documents, the
  document views whose titles the page shows, the recipient's `client_id`, `act`
  `{"sub": "ei"}`, the role, and `ehos_subject_kind` `recipient`. It lives 60 seconds at most, and
  never past `not_after`, the recipient's credential's expiry, in Unix seconds: `:expired` when
  that leaves less than a second. Not recorded here: the read it is issued for records its `jti`.
  """
  @spec issue_for_recipient_read(
          %{required(:id) => Ecto.UUID.t(), optional(atom()) => term()},
          {String.t(), String.t()},
          [String.t(), ...],
          integer()
        ) ::
          {:ok, grant_issued()} | {:error, :expired}
  def issue_for_recipient_read(
        %{id: id} = recipient,
        {application, environment},
        views,
        not_after
      )
      when is_binary(id) and is_binary(application) and is_binary(environment) and
             is_list(views) and views != [] and is_integer(not_after) do
    issued_at = Clock.unix_now()

    case min(@ei_read_lifetime_seconds, not_after - issued_at) do
      lifetime when lifetime >= 1 ->
        extra = %{
          "client_id" => "recipient:" <> id,
          "act" => %{"sub" => @ei_actor},
          "scp" => %{@ei_read_capability => %{"view" => views}},
          "ehos_subject_kind" => "recipient"
        }

        issued =
          recipient
          |> sign_at(
            issued_at,
            "#{application}/#{environment}",
            [@ei_read_capability],
            extra,
            lifetime
          )
          |> Map.put(:lifetime, lifetime)

        {:ok, issued}

      _past ->
        {:error, :expired}
    end
  end

  @doc """
  Issues the credential of an application's deployment identity, `identity_id`, acting for
  `person` (D-110): D-33's for the audience `ehos`, ten minutes, its subject the identity, an empty
  `cap`, the `client_id` the exchange names (`github-actions`), `ehos_on_behalf_of`, the person's
  id, and `ehos_github_id`, the GitHub account whose run it was issued for, which each call checks
  is still linked, and, for a pull request's run, `ehos_environment`, the one ephemeral
  environment it reaches (D-121). No application accepts the audience `ehos` (FM-17). Not
  recorded here: the exchange that issues it records it.

  It checks nothing about `identity_id`: only `Ehos.DeploymentIdentities.Exchange` calls it, with
  the id of the identity whose trust and link it has just checked.
  """
  @spec issue_for_deployment_identity(
          Ecto.UUID.t(),
          String.t(),
          Person.t(),
          pos_integer(),
          String.t() | nil
        ) :: issued()
  def issue_for_deployment_identity(
        identity_id,
        client_id,
        %Person{} = person,
        github_id,
        reaches \\ nil
      )
      when is_binary(identity_id) and is_binary(client_id) and is_integer(github_id) and
             (is_binary(reaches) or is_nil(reaches)) do
    claims = %{
      "client_id" => client_id,
      "ehos_on_behalf_of" => person.id,
      "ehos_github_id" => github_id
    }

    sign(
      %{id: identity_id},
      @ehos,
      [],
      if(reaches, do: Map.put(claims, "ehos_environment", reaches), else: claims)
    )
  end

  @doc """
  Issues the credential an application's workload gets for `person` by exchanging the credential
  its client's sign-in got for them (D-112): for the audience `ehos`, its subject the person, an
  empty `cap`, `client_id`, and `act`, the workload (RFC 8693 §4.1). It lives
  `grant_lifetime_seconds/0` at most, and never past `not_after`, the exchanged credential's
  expiry, in Unix seconds. Not recorded here: the exchange that issues it records it.
  """
  @spec issue_for_grant(Person.t(), Workload.t(), String.t(), integer()) :: grant_issued()
  def issue_for_grant(%Person{} = person, %Workload{} = workload, client_id, not_after)
      when is_binary(client_id) and is_integer(not_after) do
    lifetime = min(@grant_lifetime_seconds, not_after - Clock.unix_now())

    person
    |> sign(@ehos, [], %{"client_id" => client_id, "act" => %{"sub" => workload.id}}, lifetime)
    |> Map.put(:lifetime, lifetime)
  end

  @doc """
  Issues the credential the `mcp` role gets for `person` by exchanging their assistant token
  (D-214): for the application and environment of `target`, its `cap` `capabilities` as the
  exchange narrowed them, `client_id`, the assistant's client, and `act` `{"sub": "mcp"}`, the
  role (RFC 8693 §4.1). It lives ten minutes at most, and never past `not_after`, the assistant
  token's expiry, in Unix seconds. Not recorded here: the exchange that issues it records it.
  """
  @spec issue_for_mcp(
          Person.t(),
          {Application.t(), Environment.t()},
          [String.t()],
          String.t(),
          integer()
        ) :: grant_issued()
  def issue_for_mcp(
        %Person{} = person,
        {%Application{} = application, %Environment{} = environment},
        capabilities,
        client_id,
        not_after
      )
      when is_list(capabilities) and is_binary(client_id) and is_integer(not_after) do
    # One reading of the clock for the lifetime and the claims, so `exp` is never past `not_after`.
    issued_at = Clock.unix_now()
    lifetime = min(@lifetime_seconds, not_after - issued_at)
    extra = %{"client_id" => client_id, "act" => %{"sub" => @mcp_actor}}

    person
    |> sign_at(
      issued_at,
      audience(application, environment),
      Enum.sort(capabilities),
      extra,
      lifetime
    )
    |> Map.put(:lifetime, lifetime)
  end

  @doc "The claim of an assistant token that names the sign-in it was issued through (D-214)."
  @spec sign_in_claim() :: String.t()
  def sign_in_claim, do: @sign_in_claim

  @doc "The claim of an assistant token that names its environment by id (D-215)."
  @spec environment_claim() :: String.t()
  def environment_claim, do: @environment_claim

  @doc "The longest a credential exchanged for a person lives, in seconds (D-112)."
  @spec grant_lifetime_seconds() :: pos_integer()
  def grant_lifetime_seconds, do: @grant_lifetime_seconds

  @doc """
  Records that a credential for `audience` was refused to `person` through sign-in, naming
  `client_id`, for `reason`: `:no_capability`, or `:forbidden` for a person disabled, as `issue/2`
  says them: what `issue_for_client/4` records when it refuses, for a refusal decided before a
  transaction, which `issue_for_client/4` must not make inside one (D-66).
  """
  @spec record_refusal_for_client(Person.t(), String.t(), String.t(), refusal()) :: :ok
  def record_refusal_for_client(%Person{} = person, audience, client_id, reason \\ :no_capability) do
    details = %{"audience" => audience, "client_id" => client_id}

    about =
      case target_by_name(audience) do
        {:ok, {application, environment}} ->
          roles = RoleBindings.application_roles(person, application.id, environment.id)

          [
            scope: {:application, application.id, environment.id},
            details: Map.put(details, "roles", roles)
          ]

        {:error, :unknown_audience} ->
          [details: details]
      end

    _ =
      Audit.refused(
        Scope.api(person),
        "credential.issue",
        reason,
        [subject_id: person.id] ++ about
      )

    :ok
  end

  defp entry(:ehos), do: [details: %{"audience" => @ehos}]
  defp entry({:application, a, e}), do: [scope: {:application, a, e}]
  defp entry(_audience), do: []

  defp signed_in(%Scope{person: %Person{disabled_at: nil} = person}), do: {:ok, person}
  defp signed_in(_scope), do: {:error, :forbidden}

  # The person as they are now, read under the bindings' lock, which disabling takes: the scope's
  # copy is from the request's start.
  defp still_signed_in(%Scope{person: %Person{disabled_at: nil, id: id}}) do
    case Repo.get(Person, id) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      _disabled -> {:error, :forbidden}
    end
  end

  defp still_signed_in(_scope), do: {:error, :forbidden}

  # D-131: the console's Credentials page issues nothing to whoever may no longer open the console,
  # a page left open since included.
  defp console(person) do
    if Ehos.Authority.console?(person),
      do: :ok,
      else: {:error, :missing_capability, subject_id: person.id, capability: "ehos.console.use"}
  end

  defp target(:ehos), do: {:ok, :ehos}

  defp target({:application, application_id, environment_id}) do
    with {:ok, application_id} <- cast(application_id),
         {:ok, environment_id} <- cast(environment_id),
         %Application{} = application <- Repo.get(Application, application_id),
         %Environment{} = environment <- Repo.get(Environments.current(), environment_id) do
      {:ok, {application, environment}}
    else
      _ -> {:error, :unknown_audience}
    end
  end

  defp target(_audience), do: {:error, :unknown_audience}

  defp cast(id) when is_binary(id), do: Ecto.UUID.cast(id)
  defp cast(_id), do: :error

  # D-131: EHOS's API as oneself is the console's, decided here under the bindings' lock, for the
  # console's Credentials page and the terminal's renewal alike.
  defp issue_decided(person, :ehos, extra) do
    if capable?(person, @ehos) do
      issued = sign(person, @ehos, [], extra)
      {:ok, issued, subject_id: person.id, details: details(issued)}
    else
      {:error, :missing_capability, subject_id: person.id, capability: "ehos.console.use"}
    end
  end

  defp issue_decided(person, {application, environment}, extra) do
    roles = RoleBindings.application_roles(person, application.id, environment.id)

    # The version in force read once: what the credential carries and how the console describes
    # it are of the same version (#184).
    authority = Applications.in_force_authority(application.id, environment.id)

    capabilities =
      person
      |> RoleBindings.application_capabilities(application.id, environment.id, authority)
      |> Enum.sort()

    about = [
      scope: {:application, application.id, environment.id},
      subject_id: person.id,
      details: %{"audience" => audience(application, environment), "roles" => roles}
    ]

    if capabilities == [] do
      {:error, :no_capability, about}
    else
      described = authority |> Applications.capabilities() |> Map.take(capabilities)

      issued =
        person
        |> sign(audience(application, environment), capabilities, extra)
        |> Map.put(:described, described)

      {:ok, issued, Keyword.update!(about, :details, &Map.merge(&1, details(issued)))}
    end
  end

  # What the roles bound to `person` grant there: what a credential carries, and what sign-in asks.
  defp capabilities(person, application, environment),
    do: RoleBindings.application_capabilities(person, application.id, environment.id)

  # What the record keeps of a credential: never the token, which is a bearer secret.
  defp details(issued) do
    %{
      "audience" => issued.audience,
      "capabilities" => issued.capabilities,
      "jti" => issued.jti,
      "expires_at" => DateTime.to_iso8601(issued.expires_at)
    }
  end

  defp audience(application, environment), do: "#{application.name}/#{environment.name}"

  # `extra` adds claims beside D-33's, never in place of one. The subject is a person or, for EHOS's
  # own API, a workload (D-81).
  defp sign(%{id: _} = principal, audience, capabilities, extra, lifetime \\ @lifetime_seconds),
    do: sign_at(principal, Clock.unix_now(), audience, capabilities, extra, lifetime)

  defp sign_at(principal, issued_at, audience, capabilities, extra, lifetime) do
    %{current: %{signer: signer}} = Keys.get()
    jti = Ecto.UUID.generate()

    claims = %{
      "iss" => issuer(),
      "sub" => principal.id,
      "aud" => audience,
      "iat" => issued_at,
      "exp" => issued_at + lifetime,
      "jti" => jti,
      "cap" => capabilities
    }

    {:ok, token, _claims} = Joken.encode_and_sign(Map.merge(extra, claims), signer)

    %{
      token: token,
      audience: audience,
      capabilities: capabilities,
      described: %{},
      jti: jti,
      expires_at: DateTime.from_unix!(issued_at + lifetime)
    }
  end

  @doc """
  What the signed-in person may ask a credential for: EHOS's API, and each application ×
  environment where a role of the application is bound to them. A binding whose role the version
  in force no longer has is offered too, and refused when asked for (FM-16).
  """
  @spec audiences(Scope.t() | nil) :: [{String.t(), audience()}]
  def audiences(%Scope{person: %Person{id: person_id, disabled_at: nil}}) do
    bound = person_id |> application_bindings() |> Repo.all()

    [{"EHOS's API", :ehos}] ++
      for {application, environment, a, e} <- bound,
          do: {"#{application} in #{environment}", {:application, a, e}}
  end

  def audiences(_scope), do: []

  @doc """
  The applications × environments, `<application>/<environment>` by their names, where a role of
  the application is bound to `person`, in environments not removed: what the terminal may name at
  a renewal besides EHOS's API (D-89), as `audiences/1` offers them on the Credentials page. A
  binding that grants nothing any more is among them, and refused when asked for (FM-16).
  """
  @spec bound_audiences(Person.t()) :: [String.t()]
  def bound_audiences(%Person{id: person_id, disabled_at: nil}) do
    person_id
    |> application_bindings()
    |> where(^in_environments_not_removed())
    |> Repo.all()
    |> Enum.map(fn {application, environment, _a, _e} -> "#{application}/#{environment}" end)
  end

  def bound_audiences(%Person{}), do: []

  @typedoc """
  An application × environment where a role of the application is bound to the person, as the
  terminal reads it (D-89): its audience by name, the roles bound there and what the version in
  force grants them, each capability described (D-73). The address it is renewed for and called
  at is `Ehos.Deployments.bound_applications/1`'s.
  """
  @type bound_roles :: %{
          application: String.t(),
          environment: String.t(),
          audience: String.t(),
          roles: [String.t()],
          capabilities: [Applications.described()]
        }

  @doc """
  The applications × environments of `bound_audiences/1`, for the signed-in person, each described
  as `t:bound_roles/0`. A role the version in force no longer has is listed and grants
  nothing, and so does every role where no version is in force: the entry is there with no
  capabilities, and a credential for it is refused when asked for (FM-16). Three queries, whatever
  the number of entries.
  """
  @spec bound_roles(Scope.t() | nil) :: [bound_roles()]
  def bound_roles(%Scope{person: %Person{id: person_id, disabled_at: nil}}) do
    # In the order bound_audiences/1 gives, the database's, so the terminal and a renewal agree.
    bound =
      Repo.all(
        from [b, a, e] in held_application_roles(person_id),
          where: ^in_environments_not_removed(),
          order_by: [a.name, e.name, b.role],
          select: {{a.id, e.id}, {a.name, e.name}, b.role}
      )

    in_force =
      bound |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Applications.described_roles_in_force()

    bound
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.map(fn [{pair, {application, environment}, _role} | _] = chunk ->
      roles = Enum.map(chunk, &elem(&1, 2))

      capabilities =
        for %{name: role, capabilities: granted} <- Map.get(in_force, pair, []),
            role in roles,
            capability <- granted,
            uniq: true,
            do: capability

      %{
        application: application,
        environment: environment,
        audience: "#{application}/#{environment}",
        roles: roles,
        capabilities: Enum.sort_by(capabilities, & &1.name)
      }
    end)
  end

  def bound_roles(_scope), do: []

  # The applications × environments where a role of the application is bound to the person, by
  # name and id, each once, in order: what the Credentials page offers, and what the terminal names.
  defp application_bindings(person_id) do
    from [_b, a, e] in held_application_roles(person_id),
      distinct: true,
      order_by: [a.name, e.name],
      select: {a.name, e.name, a.id, e.id}
  end

  # What the terminal may name at a renewal: an environment not removed (D-89).
  defp in_environments_not_removed, do: dynamic([_b, _a, e], is_nil(e.removed_at))

  # The application's roles bound to the person, each with its application and environment.
  defp held_application_roles(person_id) do
    from b in RoleBinding,
      join: a in assoc(b, :application),
      join: e in assoc(b, :environment),
      where: b.principal_id == ^person_id and not like(b.role, "ehos.%")
  end

  ## Verifying

  @doc """
  Checks a credential presented to EHOS for `audience`: its signature by a key of the set, its
  issuer, its audience and its expiry. Returns its claims.
  """
  @spec verify(String.t(), String.t(), Keys.t()) :: {:ok, map()} | {:error, invalid()}
  def verify(token, audience, keys \\ Keys.get()) when is_binary(token) do
    with {:ok, signer} <- key_for(token, keys),
         {:ok, claims} <- verified(token, signer) do
      validate(claims, audience)
    end
  end

  defp key_for(token, %Keys{all: all}) do
    case Joken.peek_header(token) do
      {:ok, %{"alg" => @alg, "kid" => kid}} ->
        signer_named(all, kid)

      _other ->
        {:error, :malformed}
    end
  end

  defp signer_named(all, kid) do
    case Enum.find(all, &(&1.kid == kid)) do
      %{signer: signer} -> {:ok, signer}
      nil -> {:error, :unknown_key}
    end
  end

  # The signer is fixed to Ed25519 and to the key the `kid` names, so the header cannot choose
  # another algorithm.
  defp verified(token, signer) do
    case Joken.verify(token, signer) do
      {:ok, claims} -> {:ok, claims}
      {:error, :signature_error} -> {:error, :bad_signature}
      {:error, _reason} -> {:error, :malformed}
    end
  end

  defp validate(claims, audience) do
    now = Clock.unix_now()

    cond do
      claims["iss"] != issuer() -> {:error, :wrong_issuer}
      claims["aud"] != audience -> {:error, :wrong_audience}
      not is_integer(claims["exp"]) or claims["exp"] <= now -> {:error, :expired}
      not is_binary(claims["sub"]) -> {:error, :malformed}
      true -> {:ok, claims}
    end
  end

  ## Publishing

  @doc "The public half of every signing key, for `GET /.well-known/jwks.json`."
  @spec jwks() :: %{String.t() => [map()]}
  def jwks, do: Keys.jwks(Keys.get())
end

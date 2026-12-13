defmodule Ehos.SignIn.AssistantExchange do
  @moduledoc """
  The `mcp` role's two calls on the internal listener, each with a person's assistant token as its
  subject (D-214): the exchange, for a credential to one application in one environment, and the
  person's view of an environment. EHOS takes the person, the client and the scopes from the
  assistant token, never from the request. The internal listener admits only the role's service
  account to them (`EhosWeb.Internal.Router`), and no other exchange takes an assistant token: its
  audience is the role's address, which no other one verifies for.

  An assistant token holds one environment (D-215): its audience is that environment's address on
  the role, and it names the environment's id. The subject is refused when it does not verify as
  an assistant token (`Ehos.Credentials.verify_assistant/2`), names no person, names a person
  disabled or a sign-in that has ended: revoked, signed out, past its lifetime or past the limit
  the installation sets now for its client (`Ehos.SignIn.AssistantSignIns.live?/2`), or names an
  environment that is gone: no environment of that name exists, or the one that does has another
  id. The exchange and the view are refused,
  too, for a person who may not open the console (`ehos.console.use`), as the renewal is.

  **The exchange** takes `subject_token` and `resource`, the address of an application in an
  environment, as D-64 names it. It issues `Ehos.Credentials.issue_for_mcp/5`: ten minutes at most,
  never past the subject, carrying what the person's role bindings grant there, narrowed to what
  the assistant document in force opens, then to its queries under `ehos.mcp.read`, or its
  queries, commands and recordings with `ehos.mcp.write`. It is refused for an application in
  another environment than the subject's, for `mcp-inspector` in a production environment, for a
  client whose URL the installation no longer lists, for `mcp-inspector` turned off, and
  where nothing is left to carry. Every exchange whose subject has been
  checked is a `credential.assistant_exchange` row; a refusal is a row up to 60 a minute for each
  person and client, 60 more for refusals of capability, or for subjects that name none, on each
  node (D-145). Past 120 granted a minute
  for one person and client on a node, an exchange is refused as `:too_many_calls`, so an MCP
  server that exchanges a token in a loop cannot grow the audit log without bound either.

  **The view** takes `subject_token`, and reads the environment from it, whatever else the request
  names: for each application where the exchange would carry a capability there, what it would
  carry, the application's address, and its assistant document in force cut to those capabilities
  and their contracts, with its processes.
  It is a read, and not recorded.

  Both run on the pool `opts` names as `repo:`, the role's own, so an assistant's traffic never
  takes the data gateway's connections (`EhosWeb.Internal`).
  """

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Environments.Environment
  alias Ehos.RateLimit
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{AssistantClients, AssistantSignIns, Client, Settings}

  @access_token "urn:ietf:params:oauth:token-type:access_token"
  @action "credential.assistant_exchange"
  @read "ehos.mcp.read"
  @write "ehos.mcp.write"
  @without_console [capability: "ehos.console.use"]
  # A subject with less left than this is refused as expired: the credential would end before the
  # role could use it.
  @least_remaining_seconds 5
  # Granted exchanges for one person and client, counted on each node: as many calls as one replica
  # of the MCP server lets them make (`Ehos.Mcp.Rate`). Each replica counts its own calls, so with
  # several replicas an assistant can be refused here, but only when more than this many of its
  # calls in a minute miss the replicas' caches of credentials, which keep one for up to ten minutes.
  @granted_per_window 120
  @granted_window_ms :timer.minutes(1)

  # What the MCP server reads of a view: 8 requests, each with its body, view and answer decoded,
  # fit its memory limit (`mix ehos.mcp.memory`).
  @max_view_bytes 262_144

  @typedoc "Why the exchange or the view is refused, as the internal listener answers it."
  @type refusal :: :invalid_request | :invalid_grant | :invalid_target | :too_many_calls

  @typedoc "The exchange's answer, RFC 8693 §2.2.1's names."
  @type exchanged :: %{String.t() => String.t() | pos_integer()}

  @typedoc "What one application carries for the person in the view."
  @type application_view :: %{String.t() => term()}

  @doc """
  Exchanges `params["subject_token"]`, an assistant token, for the credential of the application
  and environment at `params["resource"]`. `opts` takes `repo:`, the pool to run on.
  """
  @spec exchange(map(), keyword()) :: {:ok, exchanged()} | {:error, refusal()}
  def exchange(params, opts \\ []) when is_map(params) do
    on_pool(opts, fn ->
      with :ok <- exchange_request(params),
           {:ok, subject} <- subject(params["subject_token"], params["resource"]) do
        decided(subject, params["resource"])
      end
    end)
  end

  @doc """
  The person's view of the environment of `params["subject_token"]`, an assistant token (D-215),
  as the JSON the internal listener answers: the environment's name and each application where
  the exchange would carry a capability there, sorted by name. `:view_too_large` when the JSON
  takes more than `max_view_bytes/0`. `opts` takes `repo:`, the pool to run on.
  """
  @spec view(map(), keyword()) :: {:ok, binary()} | {:error, refusal() | :view_too_large}
  def view(params, opts \\ []) when is_map(params) do
    on_pool(opts, fn ->
      with :ok <- view_request(params),
           {:ok, subject} <- verified_subject(params["subject_token"]),
           {:ok, person} <- live_person(subject),
           {:ok, environment} <- viewed_environment(subject) do
        applications = applications(person, environment, subject.scopes)

        environment.name
        |> encoded(applications)
        |> logged(person, environment.name, applications)
      end
    end)
  end

  @doc """
  The most bytes of JSON a view may take: the MCP server holds one decoded for each request it
  serves, so its memory limit is measured with views of this size (`mix ehos.mcp.memory`).
  """
  @spec max_view_bytes() :: pos_integer()
  def max_view_bytes, do: @max_view_bytes

  # The installation's owner finds whose view was refused, and which applications it holds.
  defp logged({:error, :view_too_large} = refused, person, environment, applications) do
    names = Enum.map_join(applications, ", ", & &1["application"])

    Logger.warning(
      "refused the view of person #{person.id} in #{environment}: larger than " <>
        "#{@max_view_bytes} bytes with the assistant documents of #{names}"
    )

    refused
  end

  defp logged(viewed, _person, _environment, _applications), do: viewed

  @doc """
  The view of `applications` in the environment `environment` as JSON, encoded once, or
  `:view_too_large` when it takes more than `max_view_bytes/0`. The applications are encoded one at
  a time, and none after the first that takes the view past the bound (#2292).
  """
  @spec encoded(String.t(), [application_view()]) :: {:ok, binary()} | {:error, :view_too_large}
  def encoded(environment, applications) do
    head = [~s({"environment":), Jason.encode_to_iodata!(environment), ~s(,"applications":[)]
    # The closing `]}` counts from the start.
    encoded(applications, [head], IO.iodata_length(head) + 2, "")
  end

  defp encoded([], parts, _bytes, _separator),
    do: {:ok, IO.iodata_to_binary(Enum.reverse(["]}" | parts]))}

  defp encoded([application | rest], parts, bytes, separator) do
    json = Jason.encode_to_iodata!(application)
    bytes = bytes + byte_size(separator) + IO.iodata_length(json)

    if bytes > @max_view_bytes,
      do: {:error, :view_too_large},
      else: encoded(rest, [json, separator | parts], bytes, ",")
  end

  ## The requests

  defp exchange_request(%{"subject_token" => token, "resource" => resource} = params)
       when is_binary(token) and is_binary(resource) do
    cond do
      params["subject_token_type"] not in [nil, @access_token] ->
        {:error, :invalid_request}

      params["requested_token_type"] not in [nil, @access_token] ->
        {:error, :invalid_request}

      Enum.any?(~w(scope audience actor_token actor_token_type), &Map.has_key?(params, &1)) ->
        {:error, :invalid_request}

      true ->
        :ok
    end
  end

  defp exchange_request(_params), do: {:error, :invalid_request}

  defp view_request(%{"subject_token" => token}) when is_binary(token), do: :ok

  defp view_request(_params), do: {:error, :invalid_request}

  ## The subject

  # What the assistant token says, once it verifies and holds every claim an assistant token has.
  defp verified_subject(token) do
    with {:ok, claims} <- Credentials.verify_assistant(token),
         %{"sub" => sub, "client_id" => client_id, "scope" => scope, "exp" => exp} <- claims,
         {:ok, person_id} <- Ecto.UUID.cast(sub),
         sign_in when is_binary(sign_in) <- claims[Credentials.sign_in_claim()],
         true <- is_binary(client_id) and is_binary(scope) do
      {:ok,
       %{
         person_id: person_id,
         client_id: client_id,
         scopes: String.split(scope, " ", trim: true),
         sign_in: sign_in,
         expires_at: exp,
         address: claims["aud"],
         environment_id: claims[Credentials.environment_claim()]
       }}
    else
      _not_an_assistant_token -> {:error, :invalid_grant}
    end
  end

  # The exchange's subject, a refusal recorded within the bound of whoever it names.
  defp subject(token, resource) do
    case verified_subject(token) do
      {:ok, subject} ->
        {:ok, subject}

      {:error, :invalid_grant} ->
        refused_unnamed(:invalid_subject, resource)
    end
  end

  defp live_person(subject) do
    with %Person{disabled_at: nil} = person <- Accounts.get_person(subject.person_id),
         true <- AssistantSignIns.live?(person.id, subject.sign_in),
         true <- Authority.console?(person) do
      {:ok, person}
    else
      _gone_disabled_ended_or_without_console -> {:error, :invalid_grant}
    end
  end

  ## The exchange

  defp decided(subject, resource) do
    case Accounts.get_person(subject.person_id) do
      %Person{} = person -> issue(person, subject, resource)
      nil -> refused_unnamed(:unknown_principal, resource)
    end
  end

  defp issue(person, subject, resource) do
    entry = [
      subject_id: person.id,
      details: %{
        "client_id" => subject.client_id,
        "scope" => Enum.join(subject.scopes, " "),
        "resource" => Audit.given(resource)
      }
    ]

    Scope.api(person)
    |> Audit.decide(@action, entry, fn -> issue_decided(person, subject, resource) end,
      bounded: [bound_key(person.id, subject.client_id)]
    )
    |> exchange_answer()
  end

  defp issue_decided(person, subject, resource) do
    # D-47: before the person and their bindings are read, as every credential is decided.
    :ok = Authority.lock_bindings(:shared)
    person = Accounts.get_person(person.id)

    cond do
      is_nil(person) -> {:error, :unknown_principal}
      not is_nil(person.disabled_at) -> {:error, :disabled}
      not AssistantSignIns.live?(person.id, subject.sign_in) -> {:error, :sign_in_ended}
      # D-131, D-214: as the renewal does; the sign-in is not ended, and serves again if the
      # person may open the console again before its refresh token passes the idle limit.
      not Authority.console?(person) -> {:error, :missing_capability, @without_console}
      # D-214: a client removed meanwhile, whose sign-ins its removal ended or will have ended.
      not in_use?(subject.client_id) -> {:error, :client_removed}
      subject.expires_at - Clock.unix_now() < @least_remaining_seconds -> {:error, :expired}
      is_nil(environment_of(subject)) -> {:error, :environment_gone}
      true -> issue_at(person, subject, addressed(resource))
    end
  end

  defp issue_at(_person, _subject, nil), do: {:error, :unknown_audience}

  # D-215: only in the subject's environment, which is no production one for `mcp-inspector`.
  defp issue_at(person, subject, {_application, environment} = target) do
    about = [scope: Credentials.audience_scope(target)]

    cond do
      environment.id != subject.environment_id ->
        {:error, :other_environment, about}

      Client.refused_in?(subject.client_id, environment) ->
        {:error, :production, about}

      true ->
        issue_carried(person, subject, target, carried(person, target, subject.scopes), about)
    end
  end

  defp issue_carried(_person, _subject, _target, [], about), do: {:error, :no_capability, about}

  defp issue_carried(person, subject, target, carried, about) do
    case within_granted(person.id, subject.client_id) do
      :ok -> issue_granted(person, subject, target, carried, about)
      {:error, :too_many_calls} -> {:error, :too_many_calls, about}
    end
  end

  # Counted once every other check has passed, as the exchange it would grant, and before it is
  # issued, so that exchanges made at once cannot pass the bound together. A grant that the
  # decision's transaction then rolls back keeps its count, until the window ends.
  defp within_granted(person_id, client_id) do
    key = "assistant_exchange.granted:" <> bound_key(person_id, client_id)

    case RateLimit.current().hit(key, @granted_window_ms, @granted_per_window, 1) do
      {:allow, _count} -> :ok
      {:deny, _retry_after_ms} -> {:error, :too_many_calls}
    end
  end

  defp issue_granted(person, subject, target, carried, about) do
    names = Enum.map(carried, & &1["capability"])

    issued =
      Credentials.issue_for_mcp(person, target, names, subject.client_id, subject.expires_at)

    details = %{
      "audience" => issued.audience,
      "capabilities" => issued.capabilities,
      "jti" => issued.jti,
      "expires_at" => DateTime.to_iso8601(issued.expires_at)
    }

    {:ok, issued, about ++ [details: details]}
  end

  defp exchange_answer({:ok, issued}) do
    {:ok,
     %{
       "access_token" => issued.token,
       "issued_token_type" => @access_token,
       "token_type" => "Bearer",
       "expires_in" => issued.lifetime
     }}
  end

  defp exchange_answer({:error, :too_many_calls}), do: {:error, :too_many_calls}
  defp exchange_answer({:error, _reason}), do: {:error, :invalid_grant}

  # A subject that names no person EHOS can trust is counted against all such subjects together.
  defp refused_unnamed(reason, resource) do
    _recorded =
      Audit.recordable_refusal_against?(["assistant:unnamed"], @action, :decision) and
        Audit.refused(Scope.governance(), @action, reason,
          details: %{"resource" => Audit.given(resource)}
        )

    {:error, :invalid_grant}
  end

  # D-145, D-214: a refused exchange is counted against its person and client together.
  defp bound_key(person_id, client_id), do: "person:#{person_id}:client:#{client_id}"

  ## What a credential carries

  # The application and environment at `address`, D-64's web address of an application in an
  # environment not removed.
  defp addressed(address) do
    with %URI{host: host} when is_binary(host) <- URI.parse(address),
         [application, environment, _domain] <- String.split(host, ".", parts: 3),
         true <- Deployments.web_address(application, environment) == address,
         {:ok, target} <- Credentials.audience_target("#{application}/#{environment}") do
      target
    else
      _no_application -> nil
    end
  end

  # D-214: what the person's role bindings grant there, of the capabilities the assistant document
  # in force opens, of the kinds the scopes allow: each the document's entry, in its order.
  defp carried(person, target, scopes),
    do: carried(person, target, scopes, in_force(target))

  defp carried(person, {application, environment}, scopes, {document, authority}) do
    held =
      RoleBindings.application_capabilities(person, application.id, environment.id, authority)

    entries(document, scopes, held)
  end

  defp entries(document, scopes, held) do
    kinds = kinds(scopes)

    for entry <- opened(document),
        entry["kind"] in kinds,
        MapSet.member?(held, entry["capability"]),
        do: entry
  end

  # The assistant document and the authority in force as one decision left them, not a decision's
  # document with the next one's authority: a deployment decides both under the application's
  # lock, which this shares until the transaction ends, the exchange's or one of its own. The
  # document is as the view serves it, so the credential carries no capability it leaves out
  # (#2241).
  defp in_force({application, environment}) do
    {:ok, pair} =
      Repo.transact(fn ->
        true = Applications.share_application(application.id)

        {:ok,
         [application.id]
         |> Deployments.assistants_in_force(environment.id)
         |> Map.get(application.id, {nil, nil})}
      end)

    pair
  end

  defp opened(%{"capabilities" => capabilities}), do: capabilities
  defp opened(nil), do: []

  defp kinds(scopes) do
    cond do
      @read in scopes and @write in scopes -> ["query", "command", "record"]
      @read in scopes -> ["query"]
      true -> []
    end
  end

  # D-215: the environment the subject's address names now, while it is the one its token names.
  defp environment_of(subject) do
    case Credentials.assistant_environment(subject.address) do
      {:ok, _address, %Environment{id: id} = environment} when id == subject.environment_id ->
        environment

      _gone ->
        nil
    end
  end

  ## The view

  defp viewed_environment(subject), do: viewed(environment_of(subject), subject.client_id)

  defp viewed(nil, _client_id), do: {:error, :invalid_grant}

  defp viewed(environment, client_id) do
    cond do
      not in_use?(client_id) -> {:error, :invalid_grant}
      Client.refused_in?(client_id, environment) -> {:error, :invalid_target}
      true -> {:ok, environment}
    end
  end

  # D-214: a listed client the installation removed, or `mcp-inspector` while the chart turns it
  # off, whose sign-ins the removal or the pruner ends: one the pruner spares, begun after its node
  # started, gets nothing either.
  defp in_use?(client_id) do
    if client_id == Client.inspector_id(),
      do: Settings.current().mcp_inspector?(),
      else: AssistantClients.listed?(client_id)
  end

  # The same number of queries however many applications the person is bound to: the role
  # bindings in one, then what is in force for all of them, from one snapshot and with no lock, so
  # the view never waits on, or deadlocks with, a deployment.
  defp applications(person, environment, scopes) do
    bound = RoleBindings.person_roles_by_application(person, environment.id)
    ids = Enum.map(bound, fn {application, _roles} -> application.id end)
    in_force = Deployments.assistants_in_force(ids, environment.id)

    for {application, roles} <- bound,
        {document, authority} <- [Map.get(in_force, application.id, {nil, nil})],
        held = RoleBindings.granted_by_authority(roles, authority),
        carried = entries(document, scopes, held),
        carried != [],
        do: application_view({application, environment}, carried, document)
  end

  defp application_view({application, environment}, carried, document) do
    contracts = MapSet.new(carried, & &1["contract"])

    %{
      "application" => application.name,
      "environment" => environment.name,
      "address" => Deployments.web_address(application.name, environment.name),
      "audience" => "#{application.name}/#{environment.name}",
      "capabilities" => carried |> Enum.map(& &1["capability"]) |> Enum.sort(),
      "document" => %{
        "schema" => document["schema"],
        "capabilities" => carried,
        "contracts" => Enum.filter(document["contracts"], &MapSet.member?(contracts, &1["id"])),
        "processes" => document["processes"]
      }
    }
  end

  defp on_pool(opts, fun), do: Repo.on_pool(Keyword.get(opts, :repo), fun)
end

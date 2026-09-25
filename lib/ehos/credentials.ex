defmodule Ehos.Credentials do
  @moduledoc """
  The credentials EHOS issues, and checks for its own API (D-24, D-33).

  A credential is a JWT signed with Ed25519 (`alg: "Ed25519"`, RFC 9864) by the current key of
  `Ehos.Credentials.Keys`, whose RFC 7638 thumbprint is its `kid`. Its claims:

  - `iss`, EHOS's public URL, and `sub`, the principal's id (D-37);
  - `aud`, exactly one: `<application>/<environment>`, or `ehos` for a call to EHOS's own API;
  - `iat`, `exp` ten minutes later, and `jti`;
  - `cap`, the capabilities that the roles bound to `sub` grant for `aud`, sorted. An `ehos`
    credential only proves who is calling: EHOS authorizes each call against its database
    (D-31), so its `cap` is empty.

  Issuance is a decision and is in the audit record. In Stage 4 it always issues for the
  signed-in person; agents have no credentials yet (D-31). A credential for an application ×
  environment where no role bound to the caller grants a capability is refused (FM-16), and EHOS
  never issues one with an empty `cap`.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials.Keys
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.RoleBindings

  @lifetime_seconds 600
  # RFC 9864's fully specified name, which deprecates the polymorphic `EdDSA`.
  @alg "Ed25519"
  @ehos "ehos"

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
          jti: String.t(),
          expires_at: DateTime.t()
        }

  @typedoc "Why a credential is not issued."
  @type refusal :: :forbidden | :unknown_audience | :no_capability

  @typedoc "Why a credential is not accepted."
  @type invalid ::
          :malformed | :unknown_key | :bad_signature | :wrong_issuer | :wrong_audience | :expired

  @doc "How long a credential lives, in seconds: ten minutes (D-33)."
  @spec lifetime_seconds() :: pos_integer()
  def lifetime_seconds, do: @lifetime_seconds

  @doc "The issuer every credential names, EHOS's public URL."
  @spec issuer() :: String.t()
  def issuer, do: :ehos |> Elixir.Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:issuer)

  ## Issuing

  @doc """
  Issues a credential for the signed-in person, for `audience`, and records the decision.

  An application credential carries the union of what the version in force grants the roles bound
  to the person in that application × environment (D-31). Where that is nothing, it is refused
  with `:no_capability`, and the record names the roles that were considered, a role the version
  in force no longer has among them.
  """
  @spec issue(Scope.t() | nil, audience()) :: {:ok, issued()} | {:error, refusal()}
  def issue(scope, audience) do
    Audit.decide(scope, "credential.issue", entry(audience), fn ->
      with {:ok, person} <- signed_in(scope),
           {:ok, target} <- target(audience) do
        issue_decided(person, target)
      end
    end)
  end

  defp entry(:ehos), do: [details: %{"audience" => @ehos}]
  defp entry({:application, a, e}), do: [scope: {:application, a, e}]
  defp entry(_audience), do: []

  defp signed_in(%Scope{person: %Person{disabled_at: nil} = person}), do: {:ok, person}
  defp signed_in(_scope), do: {:error, :forbidden}

  defp target(:ehos), do: {:ok, :ehos}

  defp target({:application, application_id, environment_id}) do
    with {:ok, application_id} <- cast(application_id),
         {:ok, environment_id} <- cast(environment_id),
         %Application{} = application <- Repo.get(Application, application_id),
         %Environment{} = environment <- Repo.get(Environment, environment_id) do
      {:ok, {application, environment}}
    else
      _ -> {:error, :unknown_audience}
    end
  end

  defp target(_audience), do: {:error, :unknown_audience}

  defp cast(id) when is_binary(id), do: Ecto.UUID.cast(id)
  defp cast(_id), do: :error

  defp issue_decided(person, :ehos) do
    issued = sign(person, @ehos, [])
    {:ok, issued, subject_id: person.id, details: details(issued)}
  end

  defp issue_decided(person, {application, environment}) do
    roles = RoleBindings.application_roles(person, application.id, environment.id)

    capabilities =
      person
      |> RoleBindings.application_capabilities(application.id, environment.id)
      |> Enum.sort()

    about = [
      scope: {:application, application.id, environment.id},
      subject_id: person.id,
      details: %{"audience" => audience(application, environment), "roles" => roles}
    ]

    if capabilities == [] do
      {:error, :no_capability, about}
    else
      issued = sign(person, audience(application, environment), capabilities)
      {:ok, issued, Keyword.update!(about, :details, &Map.merge(&1, details(issued)))}
    end
  end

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

  defp sign(person, audience, capabilities) do
    %{current: %{kid: kid, jwk: jwk}} = Keys.get()
    issued_at = System.os_time(:second)
    jti = Ecto.UUID.generate()

    claims = %{
      "iss" => issuer(),
      "sub" => person.id,
      "aud" => audience,
      "iat" => issued_at,
      "exp" => issued_at + @lifetime_seconds,
      "jti" => jti,
      "cap" => capabilities
    }

    signer = Joken.Signer.create(@alg, jwk_map(jwk), %{"kid" => kid})
    {:ok, token, _claims} = Joken.encode_and_sign(claims, signer)

    %{
      token: token,
      audience: audience,
      capabilities: capabilities,
      jti: jti,
      expires_at: DateTime.from_unix!(issued_at + @lifetime_seconds)
    }
  end

  defp jwk_map(jwk) do
    {_modules, map} = JOSE.JWK.to_map(jwk)
    map
  end

  @doc """
  What the signed-in person may ask a credential for: EHOS's API, and each application ×
  environment where a role of the application is bound to them. A binding whose role the version
  in force no longer has is offered too, and refused when asked for (FM-16).
  """
  @spec audiences(Scope.t() | nil) :: [{String.t(), audience()}]
  def audiences(%Scope{person: %Person{id: person_id, disabled_at: nil}}) do
    bound =
      Repo.all(
        from b in RoleBinding,
          join: a in assoc(b, :application),
          join: e in assoc(b, :environment),
          where: b.principal_id == ^person_id and not like(b.role, "ehos.%"),
          distinct: true,
          order_by: [a.name, e.name],
          select: {a.name, e.name, a.id, e.id}
      )

    [{"EHOS's API", :ehos}] ++
      for {application, environment, a, e} <- bound,
          do: {"#{application} in #{environment}", {:application, a, e}}
  end

  def audiences(_scope), do: []

  ## Verifying

  @doc """
  Checks a credential presented to EHOS for `audience`: its signature by a key of the set, its
  issuer, its audience and its expiry. Returns its claims.
  """
  @spec verify(String.t(), String.t(), Keys.t()) :: {:ok, map()} | {:error, invalid()}
  def verify(token, audience, keys \\ Keys.get()) when is_binary(token) do
    with {:ok, jwk} <- key_for(token, keys),
         {:ok, claims} <- verified(token, jwk) do
      validate(claims, audience)
    end
  end

  defp key_for(token, %Keys{all: all}) do
    case Joken.peek_header(token) do
      {:ok, %{"alg" => @alg, "kid" => kid}} ->
        case Enum.find(all, &(&1.kid == kid)) do
          %{jwk: jwk} -> {:ok, jwk}
          nil -> {:error, :unknown_key}
        end

      _other ->
        {:error, :malformed}
    end
  end

  # The signer is fixed to Ed25519 and to the key the `kid` names, so the header cannot choose
  # another algorithm.
  defp verified(token, jwk) do
    case Joken.verify(token, Joken.Signer.create(@alg, jwk_map(jwk))) do
      {:ok, claims} -> {:ok, claims}
      {:error, :signature_error} -> {:error, :bad_signature}
      {:error, _reason} -> {:error, :malformed}
    end
  end

  defp validate(claims, audience) do
    now = System.os_time(:second)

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

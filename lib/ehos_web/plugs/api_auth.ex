defmodule EhosWeb.Plugs.APIAuth do
  @moduledoc """
  Authenticates a call to EHOS's own API by its credential (D-31, D-33).

  The caller sends `Authorization: Bearer <credential>`, issued by EHOS for the audience `ehos`.
  It proves who is calling and carries no capability: the function the call reaches authorizes
  it against the database, as it does for the console. A valid credential of a person who is not
  disabled gives the connection `@current_scope`, with `via: :api` for the audit record.

  Anything else is answered 401 with a `WWW-Authenticate` challenge (RFC 6750) and reaches
  nothing. A credential refused on its own claims, or none, is not recorded, as a console request
  without a session is not: nothing was decided about a principal. A verified credential is
  refused on what EHOS holds: its subject is looked up, and one who does not exist is refused as
  `unknown_principal`, with no row, and one disabled as `disabled`, which is a decision on their
  state and is recorded as a refused `api.call` (D-46).
  """

  @behaviour Plug

  import Plug.Conn

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload

  @impl true
  def init(opts) do
    %{
      workloads: Keyword.get(opts, :workloads, false),
      deployment_identities: Keyword.get(opts, :deployment_identities, false)
    }
  end

  @impl true
  def call(conn, admits) do
    with {:ok, token} <- bearer(conn),
         {:ok, claims} <- Credentials.verify(token, "ehos"),
         {:ok, scope} <- principal(conn, claims, admits) do
      # D-97: what is held open past the request, a tail of the logs, ends with the credential.
      conn
      |> assign(:current_scope, scope)
      |> assign(:credential_expires_at, claims["exp"])
      |> assign(:credential_jti, claims["jti"])
    else
      {:error, reason} when reason in [:workload, :deployment_identity] ->
        forbidden(conn, reason)

      {:error, :too_many_calls} ->
        conn
        |> put_resp_header("retry-after", "60")
        |> put_status(:too_many_requests)
        |> refusal(:too_many_calls)

      {:error, reason} ->
        refuse(conn, reason)
    end
  end

  # A person, or, by the same claims, a workload (D-81) or a deployment identity (D-110): the
  # subject is one of them.
  defp principal(conn, %{"sub" => id} = claims, admits) do
    case Workloads.fetch(id) do
      %Workload{} = workload when admits.workloads ->
        {:ok, Scope.workload(workload)}

      %Workload{} = workload ->
        _ =
          Audit.refused(Scope.workload(workload), "api.call", :forbidden,
            subject_id: workload.id,
            details: request(conn, claims)
          )

        {:error, :workload}

      nil ->
        person_or_identity(conn, claims, admits)
    end
  end

  # A pipeline's credential names the client EHOS reserves for it, which EHOS signs, so a person's
  # call is never looked up as an identity's.
  defp person_or_identity(conn, claims, admits) do
    if DeploymentIdentities.credential?(claims) do
      case DeploymentIdentities.admitted(claims) do
        :not_an_identity -> {:error, :unknown_principal}
        admitted -> identity(conn, claims, admitted, admits.deployment_identities)
      end
    else
      with {:ok, person} <- person(conn, claims), do: {:ok, Scope.api(person)}
    end
  end

  # D-110: admitted only by a pipeline that says so, and only while its trust, its person, their
  # GitHub account and their capability hold, checked on each call; a refusal is recorded with the
  # identity and the person it acted for.
  defp identity(_conn, _claims, {:ok, identity}, true),
    do: {:ok, Scope.deployment_identity(%{identity | on_behalf_of: nil}, identity.on_behalf_of)}

  defp identity(conn, claims, {:ok, identity}, false),
    do: refused_identity(conn, claims, identity, :forbidden, :deployment_identity)

  defp identity(conn, claims, {:error, :revoked, identity}, _admits),
    do: refused_identity(conn, claims, identity, :revoked, :revoked)

  # A refusal names the person the credential acts for, from its claims when the person is no
  # longer theirs to load. At most 60 a minute of one credential are rows; past them it is answered
  # as a call over its limit, unrecorded, so a looping credential cannot fill the record.
  defp refused_identity(conn, claims, identity, reason, refusal) do
    case Ehos.RateLimit.hit("api_refused:credential:#{claims["jti"]}", 60_000, 60) do
      {:allow, _count} ->
        person = identity.on_behalf_of || claimed_person(claims)

        _ =
          Audit.refused(
            Scope.deployment_identity(%{identity | on_behalf_of: nil}, person),
            "api.call",
            reason,
            scope: {:application, identity.application_id},
            subject_id: identity.id,
            details: request(conn, claims)
          )

        {:error, refusal}

      {:deny, _retry_after_ms} ->
        {:error, :too_many_calls}
    end
  end

  defp claimed_person(claims) do
    case Ecto.UUID.cast(claims["ehos_on_behalf_of"]) do
      {:ok, id} -> %Person{id: id}
      :error -> nil
    end
  end

  # RFC 6750: the scheme is case-insensitive, and there is exactly one credential.
  defp bearer(conn) do
    with [header] <- get_req_header(conn, "authorization"),
         [scheme, token] when token != "" <- String.split(header, " ", parts: 2),
         "bearer" <- String.downcase(scheme) do
      {:ok, token}
    else
      _missing -> {:error, :missing}
    end
  end

  defp person(conn, %{"sub" => id} = claims) do
    case Accounts.get_person(id) do
      %Person{disabled_at: nil} = person ->
        {:ok, person}

      %Person{} = person ->
        _ =
          Audit.refused(Scope.api(person), "api.call", :disabled,
            subject_id: person.id,
            details: request(conn, claims)
          )

        {:error, :disabled}

      nil ->
        {:error, :unknown_principal}
    end
  end

  defp request(conn, claims) do
    %{
      "jti" => claims["jti"],
      # The path is as sent, slashes and all, so it is cut (D-46).
      "request" => Audit.given("#{conn.method} #{conn.request_path}")
    }
  end

  # Each refusal as `{"error", "message"}`, in docs/refusals.md's words (#314, #328).
  defp forbidden(conn, reason) do
    conn
    |> put_status(:forbidden)
    |> refusal(reason)
  end

  defp refuse(conn, :missing) do
    conn
    |> put_resp_header("www-authenticate", ~s(Bearer realm="ehos"))
    |> put_status(:unauthorized)
    |> refusal(:missing)
  end

  defp refuse(conn, reason) do
    conn
    |> put_resp_header(
      "www-authenticate",
      ~s(Bearer realm="ehos", error="invalid_token", error_description="#{reason}")
    )
    |> put_status(:unauthorized)
    |> refusal(reason)
  end

  defp refusal(conn, reason) do
    conn
    |> Phoenix.Controller.json(%{error: reason, message: message(reason)})
    |> halt()
  end

  defp message(:missing), do: "You are not signed in. Run `ehosctl login`."
  defp message(:expired), do: "Your sign-in has expired. Run `ehosctl login`."

  defp message(:unknown_key),
    do:
      "This installation does not recognise the key your credential was signed with. Sign in " <>
        "again; if it happens again, the application has not yet learned EHOS's keys."

  defp message(reason) when reason in [:bad_signature, :malformed],
    do: "Your credential is damaged or was not issued by EHOS. Sign in again."

  defp message(:wrong_issuer),
    do: "Your credential was issued by another installation. Choose this one and sign in to it."

  defp message(:wrong_audience), do: "Your credential is for another application or environment."

  defp message(:disabled),
    do: "Your account is disabled. Ask someone who manages people to enable it."

  defp message(:unknown_principal),
    do: "This installation does not know who your credential names. Sign in again."

  defp message(:workload), do: "An application's credential may only read the people."

  defp message(:deployment_identity),
    do:
      "A pipeline's credential may only make, deploy to and remove its application's ephemeral " <>
        "environments."

  defp message(:too_many_calls), do: "Too many calls. Try again in 60 seconds."

  defp message(:revoked),
    do:
      "This pipeline's credential no longer holds: its trust was removed, or the person it acts " <>
        "for was disabled, unlinked from the GitHub account, or lost ehos.application.deploy."
end

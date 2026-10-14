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
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload

  @impl true
  def init(opts), do: %{workloads: Keyword.get(opts, :workloads, false)}

  @impl true
  def call(conn, %{workloads: workloads?}) do
    with {:ok, token} <- bearer(conn),
         {:ok, claims} <- Credentials.verify(token, "ehos"),
         {:ok, scope} <- principal(conn, claims, workloads?) do
      # D-97: what is held open past the request, a tail of the logs, ends with the credential.
      conn
      |> assign(:current_scope, scope)
      |> assign(:credential_expires_at, claims["exp"])
    else
      {:error, :workload} -> forbidden(conn)
      {:error, reason} -> refuse(conn, reason)
    end
  end

  # A person, or, by the same claims, a workload (D-81): the subject is one or the other.
  defp principal(conn, %{"sub" => id} = claims, workloads?) do
    case Workloads.fetch(id) do
      %Workload{} = workload when workloads? ->
        {:ok, Scope.workload(workload)}

      %Workload{} = workload ->
        _ =
          Audit.refused(Scope.workload(workload), "api.call", :forbidden,
            subject_id: workload.id,
            details: request(conn, claims)
          )

        {:error, :workload}

      nil ->
        with {:ok, person} <- person(conn, claims), do: {:ok, Scope.api(person)}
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
  defp forbidden(conn) do
    conn
    |> put_status(:forbidden)
    |> refusal(:workload)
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
end

defmodule EhosWeb.Plugs.APIAuth do
  @moduledoc """
  Authenticates a call to EHOS's own API by its credential (D-31, D-33).

  The caller sends `Authorization: Bearer <credential>`, issued by EHOS for the audience `ehos`.
  It proves who is calling and carries no capability: the function the call reaches authorizes
  it against the database, as it does for the console. A valid credential of a person who is not
  disabled gives the connection `@current_scope`, with `via: :api` for the audit record.

  Anything else is answered 401 with a `WWW-Authenticate` challenge (RFC 6750) and reaches
  nothing, so nothing is decided and nothing is recorded.
  """

  @behaviour Plug

  import Plug.Conn

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Credentials

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    with {:ok, token} <- bearer(conn),
         {:ok, claims} <- Credentials.verify(token, "ehos"),
         {:ok, person} <- person(claims["sub"]) do
      assign(conn, :current_scope, Scope.api(person))
    else
      {:error, reason} -> refuse(conn, reason)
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

  defp person(id) do
    case Accounts.get_person(id) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      _nobody_or_disabled -> {:error, :unknown_principal}
    end
  end

  defp refuse(conn, :missing) do
    conn
    |> put_resp_header("www-authenticate", ~s(Bearer realm="ehos"))
    |> unauthorized("a credential for the audience ehos is required")
  end

  defp refuse(conn, reason) do
    conn
    |> put_resp_header(
      "www-authenticate",
      ~s(Bearer realm="ehos", error="invalid_token", error_description="#{reason}")
    )
    |> unauthorized("the credential is not accepted: #{reason}")
  end

  defp unauthorized(conn, detail) do
    conn
    |> put_status(:unauthorized)
    |> Phoenix.Controller.json(%{errors: %{detail: detail}})
    |> halt()
  end
end

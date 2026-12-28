defmodule EhosWeb.PasswordResetController do
  @moduledoc """
  "Forgot your password?" (D-163): a person gives their email address, and EHOS mails a link that
  sets a new password to it, when the address is someone's. The answer is the same for any
  address, and the link is asked for in a task of its own (`EhosWeb.LinkRequests`), so neither its
  words nor its time say whether the address is someone's.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.Mailer
  alias EhosWeb.LogInController

  @doc "`GET /people/reset-password`: asks for the address."
  @spec new(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def new(conn, _params) do
    render(conn, :page,
      form: Phoenix.Component.to_form(%{"email" => ""}, as: "person"),
      mail: Mailer.enabled?(),
      minutes: Accounts.reset_validity_in_minutes()
    )
  end

  @doc """
  `POST /people/reset-password`: asks for the link. The form is not shown without mail; one posted
  anyway asks for nothing. An address that is missing, or is not text, is one nobody has.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    if Mailer.enabled?(), do: requested(conn, params), else: back(conn)
  end

  defp requested(conn, params) do
    scope = conn.assigns.current_scope
    email = LogInController.email(params)
    url = &url(~p"/people/log-in/#{&1}")

    # D-163: the answer does not wait for the lookup, the token, the record or the mail.
    :ok = EhosWeb.LinkRequests.start(fn -> Accounts.request_password_reset(scope, email, url) end)

    conn
    |> put_flash(:info, "If EHOS knows this email address, it sends the link to it now.")
    |> back()
  end

  defp back(conn), do: redirect(conn, to: ~p"/people/reset-password")
end

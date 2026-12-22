defmodule EhosWeb.PersonSessionController do
  @moduledoc """
  Signs a person in to the console and out of it: by a sign-in link, an invitation, a reset link
  or a password, each the form that
  `EhosWeb.PersonLive.Login`, `EhosWeb.PersonLive.Confirmation` or `EhosWeb.PersonLive.Settings` posts (D-163), and records each
  sign-in.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.SignIn.{AssistantClients, Client}
  alias EhosWeb.PersonAuth
  alias EhosWeb.SignInController

  @doc """
  `POST /people/log-in`: signs a person in by a link, an invitation, a reset or a password.
  """
  # D-163: the page of an invitation link posts here, with the password the person set, or, for
  # someone who may open the console, without one.
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"_action" => "joined", "person" => %{"token" => token} = person_params})
      when is_binary(token) do
    password = Map.take(person_params, ["password", "password_confirmation"])

    case Accounts.accept_invitation(token, password) do
      {:ok, accepted} -> joined(conn, accepted, person_params)
      {:error, %Ecto.Changeset{}} -> not_joined(conn, token, :password)
      {:error, :not_found} -> refused_invitation(conn, token)
    end
  end

  def create(conn, %{
        "_action" => "joined_without_password",
        "person" => %{"token" => token} = person_params
      })
      when is_binary(token) do
    case Accounts.accept_invitation(token, :no_password) do
      {:ok, accepted} -> joined(conn, accepted, person_params)
      {:error, :password_required} -> not_joined(conn, token, :password_required)
      {:error, %Ecto.Changeset{}} -> not_joined(conn, token, :failed)
      {:error, :not_found} -> refused_invitation(conn, token)
    end
  end

  # D-163: the page of a reset link posts here, with the new password.
  def create(conn, %{"_action" => "reset", "person" => %{"token" => token} = person_params})
      when is_binary(token) do
    password = Map.take(person_params, ["password", "password_confirmation"])

    case Accounts.reset_password(token, password) do
      {:ok, {person, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)
        _ = signed_in!(person, "reset")

        conn
        |> put_flash(:info, switched(conn, person, "You set a new password and signed in."))
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :mailbox), person_params)

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "EHOS did not set your password. Enter a valid password two times.")
        |> redirect(to: ~p"/people/log-in/#{token}")

      {:error, :not_found} ->
        _ = PersonAuth.refused_link(token, "reset")
        redirect(conn, to: ~p"/people/log-in?link=refused")
    end
  end

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, "You confirmed your account and signed in.")
  end

  def create(conn, params) do
    create(conn, params, "You are signed in.")
  end

  # magic link login
  defp create(conn, %{"person" => %{"token" => token} = person_params}, info) do
    case Accounts.login_person_by_magic_link(token) do
      {:ok, {person, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)
        _ = signed_in!(person, "magic_link")

        conn
        |> put_flash(:info, switched(conn, person, info))
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :mailbox), person_params)

      _ ->
        _ = PersonAuth.refused_link(token)

        # #832: the log-in page says the link was refused, and offers a new one.
        redirect(conn, to: ~p"/people/log-in?link=refused")
    end
  end

  # Email and password, and anything else the form sends: a field missing or not a string is a
  # wrong password, recorded as one.
  defp create(conn, params, info) do
    {email, password} = password_fields(params)

    case Accounts.log_in_by_password(email, password, client(conn)) do
      {:ok, person} ->
        _ = signed_in!(person, "password")

        # D-89: only a password typed on EHOS's page, which names the client, counts for the
        # terminal.
        conn
        |> put_flash(:info, switched(conn, person, info))
        |> PersonAuth.log_in_person(
          Accounts.authenticated(person, :password),
          params["person"],
          password: true
        )

      # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
      {:error, :invalid_credentials} ->
        not_signed_in(
          conn,
          email,
          "EHOS did not sign you in. The email address or the password is not correct."
        )

      {:error, {:too_many_attempts, retry_after_ms}} ->
        not_signed_in(
          conn,
          email,
          "EHOS did not sign you in. It refused too many passwords for this email address " <>
            "or from your network. Try again in #{minutes(retry_after_ms)}."
        )
    end
  end

  defp password_fields(%{"person" => %{} = person}), do: {person["email"], person["password"]}
  defp password_fields(_malformed), do: {nil, nil}

  defp not_signed_in(conn, email, message) do
    conn
    |> put_flash(:error, message)
    |> keep_email(email)
    |> redirect(to: log_in_path(conn))
  end

  defp keep_email(conn, email) when is_binary(email),
    do: put_flash(conn, :email, String.slice(email, 0, 160))

  defp keep_email(conn, _not_a_string), do: conn

  # The client as `EhosWeb.TLSTransport` counts its connections, where the address is the
  # client's; behind a proxy that ends TLS, every request is the proxy's, and none is counted.
  defp client(conn) do
    if EhosWeb.Settings.current().client_addresses?(),
      do: EhosWeb.TLSTransport.client_address(conn.remote_ip)
  end

  defp minutes(ms) when ms <= 60_000, do: "1 minute"
  defp minutes(ms), do: "#{div(ms + 59_999, 60_000)} minutes"

  # The landing is the application environment the invitation was made for (D-163).
  defp joined(conn, {person, tokens_to_disconnect, target}, person_params) do
    PersonAuth.disconnect_sessions(tokens_to_disconnect)
    _ = signed_in!(person, "invitation")

    conn
    |> put_flash(:info, switched(conn, person, "You created your account and signed in."))
    |> PersonAuth.log_in_person(Accounts.authenticated(person, :mailbox), person_params,
      landing: target
    )
  end

  # The link is still unused: the page asks again.
  defp not_joined(conn, token, :password) do
    conn
    |> put_flash(:error, "EHOS did not create your account. Enter a valid password two times.")
    |> redirect(to: ~p"/people/log-in/#{token}")
  end

  defp not_joined(conn, token, :password_required) do
    conn
    |> put_flash(:error, "EHOS did not create your account. Set a password to create it.")
    |> redirect(to: ~p"/people/log-in/#{token}")
  end

  defp not_joined(conn, token, :failed) do
    conn
    |> put_flash(:error, "EHOS did not create your account. Open the link again.")
    |> redirect(to: ~p"/people/log-in/#{token}")
  end

  defp refused_invitation(conn, token) do
    _ = PersonAuth.refused_link(token, "invitation")
    redirect(conn, to: ~p"/people/log-in?link=refused")
  end

  # #832: a password refused on the re-authentication page asks for it there again.
  # Someone whose session ended meanwhile has nothing to re-authenticate, and logs in.
  defp log_in_path(%{params: %{"from" => "reauthenticate"}, assigns: %{current_scope: %Scope{}}}),
    do: ~p"/people/reauthenticate"

  defp log_in_path(_conn), do: ~p"/people/log-in"

  @doc """
  `POST /people/update-password`: sets the signed-in person's password and reissues their session,
  with the time of its sign-in and its factors (D-257): a change of password is no new sign-in.
  """
  @spec update_password(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update_password(conn, %{"person" => person_params}) do
    scope = conn.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)
    # A request made without the settings page can send anything as the person's fields; it is
    # refused as invalid.
    person_params = if is_map(person_params), do: person_params, else: %{}
    session = get_session(conn, :person_token)

    case Accounts.update_person_password(scope, person_params, session: session) do
      {:ok, {_person, expired_tokens, reissued}} ->
        # disconnect all existing LiveViews with old sessions
        PersonAuth.disconnect_sessions(expired_tokens)

        conn
        |> put_flash(:info, "You changed your password.")
        |> PersonAuth.put_reissued_token(reissued)
        |> redirect(to: ~p"/account/profile")

      # The settings page validates first, so only a request made without it, by someone disabled
      # since the page was loaded, or from a session that ended meanwhile, gets here.
      {:error, _refused} ->
        conn
        |> put_flash(:error, "EHOS did not change your password. Enter the new password again.")
        |> redirect(to: ~p"/account/profile")
    end
  end

  @doc "`DELETE /people/log-out`: signs the person out of the console."
  # From the login page of an application's sign-in, "Not you? Log out" keeps that sign-in (#179);
  # from the page refusing one, "Sign in as someone else" begins its request again (#830).
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"continue" => "sign-in"} = params) do
    case PersonAuth.log_out_person_for_sign_in(conn, params["request"]) do
      {:ok, conn} -> put_flash(conn, :info, "You are signed out. Sign in to continue.")
      :none -> delete(conn, Map.drop(params, ["continue", "request"]))
    end
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "You are signed out.")
    |> PersonAuth.log_out_person()
  end

  @doc "`DELETE /people/log-in/sign-in`: ends a terminal's or the MCP Inspector's sign-in in progress."
  # #410: from the log-in page, someone signed in who did not mean to sign a terminal in ends the
  # terminal's sign-in in progress. Left in the session, it would take every later log-in back to
  # the terminal's request, which sends them to log in again, each time for another 30 minutes.
  # An application's sign-in begun since, in another tab, has replaced it and is left be.
  @spec cancel_sign_in(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def cancel_sign_in(conn, _params) do
    pending =
      SignInController.pending_sign_in(
        get_session(conn, :person_return_to),
        get_session(conn, :sign_in)
      )

    # D-214: the MCP Inspector's too, a program on this computer as the terminal is, and a listed
    # assistant's client, which also signs in with the password alone.
    conn =
      if pending &&
           (pending.client_id in Client.loopback_ids() or
              AssistantClients.url?(pending.client_id)),
         do:
           conn
           |> delete_session(:person_return_to)
           |> delete_session(:sign_in)
           |> delete_session(:signed_in_for),
         else: conn

    redirect(conn, to: ~p"/")
  end

  # #832: a log-in as someone else than the browser was signed in as has signed them out; it says so.
  defp switched(conn, person, info) do
    case PersonAuth.replaced_person(conn.assigns.current_scope, person) do
      nil ->
        info

      replaced ->
        "#{info} EHOS signed out #{replaced.email}. You are #{person.email} now."
    end
  end

  # D-39: the row is written before the session exists, so there is no session without one.
  defp signed_in!(person, method) do
    _ =
      Audit.allowed!(Scope.for_person(person), "session.sign_in", details: %{"method" => method})
  end
end

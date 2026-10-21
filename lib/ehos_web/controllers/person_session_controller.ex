defmodule EhosWeb.PersonSessionController do
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.SignIn.Client
  alias EhosWeb.PersonAuth
  alias EhosWeb.SignInController

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, "Person confirmed successfully.")
  end

  def create(conn, params) do
    create(conn, params, "Welcome back!")
  end

  # magic link login
  defp create(conn, %{"person" => %{"token" => token} = person_params}, info) do
    case Accounts.login_person_by_magic_link(token) do
      {:ok, {person, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)
        _ = signed_in!(person, "magic_link")

        conn
        |> put_flash(:info, switched(conn, person, info))
        |> PersonAuth.log_in_person(person, person_params)

      _ ->
        _ = PersonAuth.refused_link(token)

        # #832: the log-in page says the link was refused, and offers a new one.
        redirect(conn, to: ~p"/people/log-in?link=refused")
    end
  end

  # email + password login
  defp create(
         conn,
         %{"person" => %{"email" => email, "password" => password} = person_params},
         info
       )
       when is_binary(email) and is_binary(password) do
    if person = Accounts.get_person_by_email_and_password(email, password) do
      _ = signed_in!(person, "password")

      # D-89: only a password typed on EHOS's page, which names the client, counts for the terminal.
      conn
      |> put_flash(:info, switched(conn, person, info))
      |> PersonAuth.log_in_person(person, person_params, password: true)
    else
      _ = refused_password(email)

      # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
      conn
      |> put_flash(:error, "Invalid email or password")
      |> put_flash(:email, String.slice(email, 0, 160))
      |> redirect(to: log_in_path(conn))
    end
  end

  # A request can send a map, a list or nothing for either field. It is refused and recorded as a
  # wrong password, naming the person when the address is someone's.
  defp create(conn, params, _info) do
    _ =
      case params do
        %{"person" => %{"email" => email}} when is_binary(email) -> refused_password(email)
        _malformed -> refused_password(nil)
      end

    conn
    |> put_flash(:error, "Invalid email or password")
    |> redirect(to: log_in_path(conn))
  end

  # #832: a password refused on the re-authentication page asks for it there again.
  # Someone whose session ended meanwhile has nothing to re-authenticate, and logs in.
  defp log_in_path(%{params: %{"from" => "reauthenticate"}, assigns: %{current_scope: %Scope{}}}),
    do: ~p"/people/reauthenticate"

  defp log_in_path(_conn), do: ~p"/people/log-in"

  def update_password(conn, %{"person" => person_params}) do
    scope = conn.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)
    # A request made without the settings page can send anything as the person's fields; it is
    # refused as invalid.
    person_params = if is_map(person_params), do: person_params, else: %{}

    case Accounts.update_person_password(scope, person_params) do
      {:ok, {person, expired_tokens}} ->
        # disconnect all existing LiveViews with old sessions
        PersonAuth.disconnect_sessions(expired_tokens)

        # Signed in again as the person whose password it is, whatever else the form sent, and
        # authenticated now, with the password they have just given, as a sign-in is.
        _ = signed_in!(person, "password")

        conn
        |> put_session(:person_return_to, ~p"/people/settings")
        |> put_flash(:info, "Password updated successfully!")
        |> PersonAuth.log_in_person(
          %{person | authenticated_at: DateTime.utc_now(:second)},
          person_params
        )

      # The settings page validates first, so only a request made without it, or by someone
      # disabled since the page was loaded, gets here.
      {:error, _refused} ->
        conn
        |> put_flash(:error, "The password was not changed.")
        |> redirect(to: ~p"/people/settings")
    end
  end

  # From the login page of an application's sign-in, "Not you? Log out" keeps that sign-in (#179).
  def delete(conn, %{"continue" => "sign-in"} = params) do
    case PersonAuth.log_out_person_for_sign_in(conn) do
      {:ok, conn} -> put_flash(conn, :info, "Logged out. Sign in to continue.")
      :none -> delete(conn, Map.delete(params, "continue"))
    end
  end

  # #830: "Sign in as someone else", from the page refusing a sign-in, goes back to the application,
  # whose sign-in starts again for whoever signs in next. Its address is the client's own, never one
  # the request names.
  def delete(conn, %{"continue" => "application", "client_id" => client_id} = params) do
    case Ehos.SignIn.application_of(client_id, nil) do
      %{address: address} when is_binary(address) ->
        PersonAuth.log_out_person(conn, external: address)

      _none ->
        delete(conn, Map.drop(params, ["continue", "client_id"]))
    end
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "Logged out successfully.")
    |> PersonAuth.log_out_person()
  end

  # #410: from the log-in page, someone signed in who did not mean to sign a terminal in ends the
  # terminal's sign-in in progress. Left in the session, it would take every later log-in back to
  # the terminal's request, which sends them to log in again, each time for another 30 minutes.
  # An application's sign-in begun since, in another tab, has replaced it and is left be.
  def cancel_sign_in(conn, _params) do
    pending =
      SignInController.pending_sign_in(
        get_session(conn, :person_return_to),
        get_session(conn, :sign_in)
      )

    conn =
      if pending && pending.client_id == Client.terminal_id(),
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
        "#{info} You are logged in as #{person.email}; #{replaced.email} was signed out."
    end
  end

  # D-39: the row is written before the session exists, so there is no session without one.
  defp signed_in!(person, method) do
    _ =
      Audit.allowed!(Scope.for_person(person), "session.sign_in", details: %{"method" => method})
  end

  # The person is named when the address is someone's, and the address is kept nowhere.
  defp refused_password(email) do
    {reason, subject_id} =
      case email && Accounts.get_person_by_email(email) do
        nil -> {:invalid_credentials, nil}
        %Person{disabled_at: %DateTime{}} = person -> {:disabled, person.id}
        person -> {:invalid_credentials, person.id}
      end

    _ =
      Audit.refused(nil, "session.sign_in", reason,
        subject_id: subject_id,
        details: %{"method" => "password"}
      )
  end
end

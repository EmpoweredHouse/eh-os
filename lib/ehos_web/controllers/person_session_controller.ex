defmodule EhosWeb.PersonSessionController do
  @moduledoc """
  Signs a person in to the console and out of it: by a sign-in link, an invitation, a reset link
  or a password, each the form that
  `EhosWeb.LogInController`, `EhosWeb.MailedLinkController` or `EhosWeb.PersonLive.Settings` shows
  (D-163). The session's start records each sign-in.

  A person who has a second factor gives it on every way in (D-257): on the page of a link, with
  the link, and after a password on the page of `EhosWeb.SecondFactorController`, which the password
  leaves a mark for. A passkey stands for the code on each of them, and alone, from the log-in page, signs
  a person in.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.SignIn.{AssistantClients, Client}

  alias EhosWeb.{
    LogInController,
    MailedLinkController,
    Passkeys,
    PersonAuth,
    SecondFactorController,
    SignInController
  }

  # D-257: what Ehos.Accounts answers for a second factor it refused.
  defguardp second_factor_refusal?(refusal)
            when refusal in [:second_factor_required, :invalid_code, :invalid_passkey, :stopped] or
                   (is_tuple(refusal) and elem(refusal, 0) == :too_many_attempts)

  @doc """
  `POST /people/log-in`: signs a person in by a link, an invitation, a reset or a password.
  """
  # D-163: the page of an invitation link posts here, with the password the person set, or, for
  # someone who may open the console, without one.
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"_action" => "joined", "person" => %{"token" => token} = person_params})
      when is_binary(token) do
    password = Map.take(person_params, ["password", "password_confirmation"])

    case Accounts.accept_invitation(token, password, Passkeys.second_factor(person_params)) do
      {:ok, accepted} ->
        joined(conn, accepted, person_params)

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(
          :error,
          "EHOS did not create your account. Enter a valid password two times."
        )
        |> MailedLinkController.refused_password(token, person_params, "invitation")

      {:error, :not_found} ->
        refused_invitation(conn, token)

      {:error, refusal} when second_factor_refusal?(refusal) ->
        second_factor_refused(conn, refusal, ~p"/people/log-in/#{token}")
    end
  end

  def create(conn, %{
        "_action" => "joined_without_password",
        "person" => %{"token" => token} = person_params
      })
      when is_binary(token) do
    case Accounts.accept_invitation(token, :no_password, Passkeys.second_factor(person_params)) do
      {:ok, accepted} ->
        joined(conn, accepted, person_params)

      {:error, :password_required} ->
        not_joined(conn, token, :password_required)

      {:error, %Ecto.Changeset{}} ->
        not_joined(conn, token, :failed)

      {:error, :not_found} ->
        refused_invitation(conn, token)

      {:error, refusal} when second_factor_refusal?(refusal) ->
        second_factor_refused(conn, refusal, ~p"/people/log-in/#{token}")
    end
  end

  # D-163: the page of a reset link posts here, with the new password.
  def create(conn, %{"_action" => "reset", "person" => %{"token" => token} = person_params})
      when is_binary(token) do
    password = Map.take(person_params, ["password", "password_confirmation"])

    case Accounts.reset_password(token, password, Passkeys.second_factor(person_params)) do
      {:ok, {authentication, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(
          :info,
          switched(conn, authentication.person, "You set a new password and signed in.")
        )
        |> PersonAuth.log_in_person(authentication, person_params, method: "reset")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "EHOS did not set your password. Enter a valid password two times.")
        |> MailedLinkController.refused_password(token, person_params, "reset")

      {:error, :not_found} ->
        _ = PersonAuth.refused_link(token, "reset")
        redirect(conn, to: ~p"/people/log-in?link=refused")

      {:error, refusal} when second_factor_refusal?(refusal) ->
        second_factor_refused(conn, refusal, ~p"/people/log-in/#{token}")
    end
  end

  # D-257: the question after a password posts here, with the code and, when it asks for one, a
  # new password.
  def create(conn, %{"_action" => "second_factor", "person" => %{} = person_params}) do
    # D-261: a page left open while another sign-in started names the first person, so its answer
    # is for nobody, and nothing in it is checked.
    if SecondFactorController.current_attempt?(conn, person_params["attempt"]),
      do: sign_in_with_second_factor(conn, person_params),
      else: second_factor_refused(conn, :another_attempt, ~p"/people/second-factor")
  end

  # D-257: a passkey alone, from the log-in page, is both factors. It counts for the terminal, as a
  # password typed on EHOS's page does: the passkey answered a challenge of this console only.
  def create(conn, %{"_action" => "passkey", "person" => %{} = person_params}) do
    answer = Passkeys.answer(person_params, :sign_in)

    case Accounts.log_in_by_passkey(Passkeys.relying_party(), answer) do
      {:ok, authentication} ->
        conn
        |> put_flash(:info, switched(conn, authentication.person, "You are signed in."))
        |> PersonAuth.log_in_person(authentication, person_params, password: true)

      {:error, :invalid_passkey} ->
        not_signed_in(
          conn,
          nil,
          "EHOS did not sign you in with this passkey. EHOS does not know it, or it did not " <>
            "accept its answer. Try again, or sign in with your password."
        )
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
    case Accounts.log_in_by_link(token, Passkeys.second_factor(person_params)) do
      {:ok, {authentication, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(:info, switched(conn, authentication.person, info))
        |> PersonAuth.log_in_person(authentication, person_params)

      {:error, refusal} when second_factor_refusal?(refusal) ->
        second_factor_refused(conn, refusal, ~p"/people/log-in/#{token}")

      # D-257: the link stays unused; a reset link sets the new password and signs in.
      {:error, :new_password_required} ->
        conn
        |> put_flash(:error, new_password_message())
        |> redirect(to: ~p"/people/log-in")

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
        signed_in_with_password(conn, person, params, info)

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

  # D-257: a person who has a second factor is asked for it next, and so is a person whose factors
  # someone else removed, for a people manager's code and a new password, where there is no mail.
  # The browser keeps only a mark of the password, which opens nothing, and the choice to stay
  # signed in.
  defp signed_in_with_password(conn, person, params, info) do
    case Accounts.after_password(person) do
      :session ->
        # D-89: only a password typed on EHOS's page, which names the client, counts for the
        # terminal.
        conn
        |> put_flash(:info, switched(conn, person, info))
        |> PersonAuth.log_in_person(
          Accounts.authenticated(person, :password),
          params["person"],
          password: true
        )

      {:error, :new_password_required} ->
        not_signed_in(conn, person.email, new_password_message())

      _question ->
        conn
        |> put_session(:second_factor, %{
          "mark" => Accounts.second_factor_mark(person),
          "attempt" => Ecto.UUID.generate(),
          "remember_me" => get_in(params, ["person", "remember_me"]),
          "for" => PersonAuth.password_typed_for(conn)
        })
        |> redirect(to: ~p"/people/second-factor")
    end
  end

  defp sign_in_with_second_factor(conn, person_params) do
    pending = get_session(conn, :second_factor) || %{}
    new_password = new_password(person_params)

    typed = Passkeys.second_factor(person_params)

    case Accounts.sign_in_with_second_factor(pending["mark"], typed, new_password) do
      {:ok, {authentication, tokens_to_disconnect}} ->
        PersonAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> delete_session(:second_factor)
        |> put_flash(:info, switched(conn, authentication.person, "You are signed in."))
        # D-89, as amended by D-257: a password with its second factor, typed on EHOS's page,
        # counts for the terminal, only for the request it was typed for.
        |> PersonAuth.log_in_person(
          authentication,
          %{"remember_me" => pending["remember_me"]},
          password: typed_for_this?(conn, pending)
        )

      {:error, refusal} when refusal in [:expired, :changed] ->
        conn
        |> delete_session(:second_factor)
        |> put_flash(
          :error,
          "EHOS did not sign you in. The time to enter a code ended, or your account changed. " <>
            "Sign in again."
        )
        |> redirect(to: ~p"/people/log-in")

      {:error, :invalid_code} ->
        second_factor_refused(conn, invalid_code(pending["mark"]), ~p"/people/second-factor")

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_flash(:error, "EHOS did not sign you in. Enter a valid new password two times.")
        |> SecondFactorController.refused_password(changeset)

      {:error, refusal} ->
        second_factor_refused(conn, refusal, ~p"/people/second-factor")
    end
  end

  # D-257: after someone else removed the person's second factors, the old password alone opens
  # nothing; with mail, a reset link sets the new one.
  defp new_password_message,
    do:
      "EHOS did not sign you in. Someone reset the two-factor authentication (2FA) of your " <>
        "account, and your old password alone no longer signs you in. Set a new password first: select " <>
        "\"Forgot your password?\" and open the link that EHOS sends you."

  defp typed_for_this?(conn, %{"for" => for_request}) when is_binary(for_request),
    do: PersonAuth.password_typed_for(conn) == for_request

  defp typed_for_this?(_conn, _pending), do: false

  defp new_password(%{"password" => _password} = params),
    do: Map.take(params, ["password", "password_confirmation"])

  defp new_password(_params), do: nil

  # D-257: the question asks for a people manager's code after a removal, and says so on refusal.
  defp invalid_code(mark) do
    case Accounts.second_factor_question(mark) do
      {:ok, %{ask: :mailbox_code}} -> :invalid_mailbox_code
      _other -> :invalid_code
    end
  end

  defp second_factor_refused(conn, refusal, back_to) do
    conn
    |> put_flash(:error, second_factor_message(refusal))
    |> redirect(to: back_to)
  end

  defp second_factor_message(:second_factor_required),
    do: "EHOS did not sign you in. Enter the code that your app shows, or a recovery code."

  defp second_factor_message(:another_attempt),
    do:
      "EHOS did not sign you in. Another sign-in started in this browser after you opened that " <>
        "page. Check the account on this page, and answer for it."

  defp second_factor_message(:invalid_code),
    do:
      "EHOS did not sign you in. The code is not correct, or it was used before. " <>
        "Enter the code that your app shows now."

  defp second_factor_message(:invalid_passkey),
    do:
      "EHOS did not sign you in. It did not accept the answer of your passkey. " <>
        "Use your passkey again, or enter a code."

  defp second_factor_message(:invalid_mailbox_code),
    do:
      "EHOS did not sign you in. The code is not correct, or it expired. " <>
        "Ask the person who manages people for a new code."

  defp second_factor_message({:too_many_attempts, retry_after_ms}),
    do:
      "EHOS did not sign you in. It refused too many codes. " <>
        "Try again in #{minutes(retry_after_ms)}."

  defp second_factor_message(:stopped),
    do:
      "EHOS did not sign you in. It refused too many wrong codes in a row, and accepts no " <>
        "code from your app now. Enter a recovery code."

  defp second_factor_message(:new_password_required),
    do: "EHOS did not sign you in. Set a new password with your code."

  defp password_fields(%{"person" => %{} = person}), do: {person["email"], person["password"]}
  defp password_fields(_malformed), do: {nil, nil}

  defp not_signed_in(conn, email, message) do
    conn
    |> put_flash(:error, message)
    |> keep_email(email)
    |> redirect(to: LogInController.path(conn))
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
  defp joined(conn, {authentication, tokens_to_disconnect, target}, person_params) do
    PersonAuth.disconnect_sessions(tokens_to_disconnect)

    conn
    |> put_flash(
      :info,
      switched(conn, authentication.person, "You created your account and signed in.")
    )
    |> PersonAuth.log_in_person(authentication, person_params,
      landing: target,
      method: "invitation"
    )
  end

  # The link is still unused: the page asks again.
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

  @doc """
  `POST /people/update-password`: sets the signed-in person's password and reissues their session,
  with the time of its sign-in and its factors (D-257): a change of password is no new sign-in. A
  person who has a password gives it too, counted with the wrong passwords of the log-in page.
  """
  @spec update_password(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update_password(conn, %{"person" => person_params}) do
    scope = conn.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)
    # A request made without the settings page can send anything as the person's fields; it is
    # refused as invalid.
    person_params = if is_map(person_params), do: person_params, else: %{}
    session = get_session(conn, :person_token)

    case Accounts.update_person_password(scope, person_params,
           session: session,
           client: client(conn)
         ) do
      {:ok, {_person, expired_tokens, reissued}} ->
        # disconnect all existing LiveViews with old sessions
        PersonAuth.disconnect_sessions(expired_tokens)

        conn
        |> put_flash(:info, "You changed your password.")
        |> PersonAuth.put_reissued_token(reissued)
        |> redirect(to: ~p"/account/profile")

      {:error, :invalid_credentials} ->
        conn
        |> put_flash(
          :error,
          "EHOS did not change your password. The current password is not correct."
        )
        |> redirect(to: ~p"/account/profile")

      {:error, {:too_many_attempts, retry_after_ms}} ->
        conn
        |> put_flash(
          :error,
          "EHOS did not change your password. It refused too many passwords for your email " <>
            "address or from your network. Try again in #{minutes(retry_after_ms)}."
        )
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
end

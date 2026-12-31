defmodule EhosWeb.PersonAuth do
  @moduledoc """
  Signs people in and out of the console: the session plugs and LiveView hooks that
  `mix phx.gen.auth` generates, kept as generated (D-24).
  """

  use EhosWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Ehos.Accounts
  alias Ehos.Accounts.{Authentication, Factors, Scope}
  alias Ehos.Audit

  # Make the remember me cookie valid for 14 days. This should match
  # the session validity setting in PersonToken. A session reissued keeps its sign-in's end
  # (D-257), so the cookie of a session that ends sooner names a token that is no longer live.
  @max_cookie_age_in_days 14
  @remember_me_options [
    sign: true,
    max_age: @max_cookie_age_in_days * 24 * 60 * 60,
    same_site: "Lax"
  ]

  # How old the session token should be before a new one is issued. When a request is made
  # with a session token older than this value, then a new session token will be created
  # and the session and remember-me cookies (if set) will be updated with the new token.
  # A reissued token keeps the time of the sign-in, so the session still ends at its limit from
  # the sign-in (D-257).
  @session_reissue_age_in_days 7

  # An open page checks its session's end at least this often, so a timer never waits past what
  # `Process.send_after/3` can hold, and a clock that moved is read again.
  @max_session_check_ms 24 * 60 * 60 * 1000
  # D-257 (#2952): a page of a session with one factor reads its end at least this often, since a
  # change of the requirement of a second factor made on another replica is not told to it: EHOS's
  # nodes form no cluster (D-26).
  @one_factor_check_ms 5 * 60 * 1000

  @doc """
  Logs the person in: starts a new session for `authentication`, a sign-in just made (D-257).

  Redirects to the session's `:person_return_to` path
  or falls back to the `signed_in_path/1`. `landing: {application_id, environment_id}` names the
  application environment the home page takes them to, when nothing else returns (D-163).
  `method:` names how they signed in, for the audit record: `"password"` or `"magic_link"` by the
  first factor when not given (`"passkey"` for a passkey alone), or `"reset"` or `"invitation"`.
  """
  @spec log_in_person(Plug.Conn.t(), Authentication.t(), map(), keyword()) :: Plug.Conn.t()
  def log_in_person(
        conn,
        %Authentication{} = authentication,
        params \\ %{},
        opts \\ []
      ) do
    method = Keyword.get_lazy(opts, :method, fn -> method(authentication) end)

    case start_session(conn, authentication, params, method) do
      {:ok, started} -> signed_in(started, conn, authentication, opts)
      {:error, reason} -> not_started(conn, reason)
    end
  end

  defp method(%Authentication{factors: %{first: :password}}), do: "password"
  defp method(%Authentication{factors: %{first: :mailbox}}), do: "magic_link"
  defp method(%Authentication{factors: %{first: :passkey}}), do: "passkey"

  defp signed_in(started, conn, %Authentication{person: person} = authentication, opts) do
    person_return_to = return_to(conn)
    pending = if Keyword.get(opts, :password, false), do: pending_sign_in(conn)
    to = person_return_to || after_log_in_path(conn, person)

    started
    |> told_of_second_factor_changes(person, to)
    |> signed_in_for(pending, person_return_to)
    |> delete_session(:person_return_to)
    |> delete_session(:sign_in)
    # Left by a sign-in begun before `:sign_in` replaced it.
    |> delete_session(:sign_in_why)
    |> delete_session(:landing)
    |> landing(to, Keyword.get(opts, :landing))
    |> second_factor_asked(authentication, to)
  end

  # D-257 (#2952): while a day for the requirement of a second factor is set and it covers the
  # person, a sign-in with none goes to the page that adds one. Before the day the page reminds the
  # person, who can go on to where the sign-in was going; from the day it is the one page the
  # session opens, and goes on there once a factor is added.
  defp second_factor_asked(conn, %Authentication{person: person, factors: factors}, to) do
    if Factors.count(factors) == 1 and Accounts.second_factor_required_from(person),
      do:
        conn |> put_session(:after_second_factor, to) |> redirect(to: ~p"/account/second-factor"),
      else: conn |> delete_session(:after_second_factor) |> redirect(to: to)
  end

  # D-257: where EHOS sends no mail, the console tells the person of each change to their second
  # factors at their next sign-in to the console. A sign-in that returns to an application keeps
  # them for the next one, which shows a page of the console.
  defp told_of_second_factor_changes(conn, person, to) do
    with nil <- EhosWeb.SignInController.returning_client(to),
         [_ | _] = notices <- Accounts.take_second_factor_notices(person) do
      put_flash(conn, :error, second_factor_notices(notices))
    else
      _none -> conn
    end
  end

  defp second_factor_notices(notices) do
    changes =
      Enum.map_join(notices, " ", fn %{change: change, at: at} ->
        "On #{Calendar.strftime(at, "%d %B %Y at %H:%M")} UTC, #{second_factor_change(change)}."
      end)

    "The two-factor authentication (2FA) of your account changed since you last signed in. #{changes} " <>
      what_to_do(Enum.map(notices, & &1.change))
  end

  # A change made as the person asks them to set a new password if it was not them. One that a
  # person who manages people, or the server, made needed a new password already. A passkey added
  # signs in alone, past a new password, so it goes first, as in the mail.
  defp what_to_do(changes) do
    cond do
      :passkey_added in changes ->
        "If it was not you, tell a person who manages people now. Remove the passkey that you " <>
          "do not know, on the tab 2FA of your account. Then set a new password."

      Enum.any?(changes, &(&1 in Accounts.own_second_factor_changes())) ->
        "If it was not you, set a new password now, and tell a person who manages people."

      true ->
        "If you did not ask for it, tell a person who manages people."
    end
  end

  defp second_factor_change(:added), do: "someone signed in as you added an authenticator app"
  defp second_factor_change(:removed), do: "someone signed in as you removed an authenticator app"
  defp second_factor_change(:passkey_added), do: "someone signed in as you added a passkey"
  defp second_factor_change(:passkey_removed), do: "someone signed in as you removed a passkey"

  defp second_factor_change(:recovery_codes),
    do: "someone signed in as you made new recovery codes"

  defp second_factor_change(:removed_by_manager),
    do: "a person who manages people reset your 2FA"

  defp second_factor_change(:count_again),
    do: "a person who manages people started your count of wrong codes again"

  defp second_factor_change(:removed_on_server),
    do:
      "the installation administrator reset your sign-in on the server, and removed your " <>
        "passkeys and authenticator apps if you had any"

  # #2823: the password changed, or the person was disabled, while they signed in. Nothing started,
  # and the session the browser held stays as it was.
  # D-257: a way in that did not ask for the second factor of a person who has one starts nothing.
  defp not_started(conn, reason) do
    conn
    |> clear_flash()
    |> put_flash(:error, not_started_message(reason))
    |> redirect(to: ~p"/people/log-in")
  end

  defp not_started_message(:changed),
    do: "EHOS did not sign you in. Your account changed meanwhile. Sign in again."

  defp not_started_message(:new_password_required),
    do:
      "EHOS did not sign you in. Someone reset the two-factor authentication (2FA) of your " <>
        "account. Set a new password first."

  defp not_started_message(:second_factor_required),
    do:
      "EHOS did not sign you in. Your account has two-factor authentication (2FA). Sign in again, and enter your code."

  # D-163: a log-in that lands on the home page marks the session, so that the home page takes a
  # person who may not open the console on to an application: the one an invitation was made for,
  # when it names one. Only that first visit does; a log-in that goes anywhere else leaves no mark.
  defp landing(conn, "/", {application_id, environment_id}),
    do: put_session(conn, :landing, [application_id, environment_id])

  defp landing(conn, "/", nil), do: put_session(conn, :landing, [])
  defp landing(conn, _to, _target), do: conn

  # #832: someone logging in over another person's session starts on the home page, not on the
  # settings the other person's re-authentication returns to.
  defp after_log_in_path(conn, person) do
    if replaced_person(conn.assigns[:current_scope], person),
      do: ~p"/",
      else: signed_in_path(conn)
  end

  @doc """
  The person signed in under `scope` when `person` is someone else: whom a log-in as `person` signs
  out (#832). `nil` when nobody is signed in, or it is `person` themselves.
  """
  @spec replaced_person(Scope.t() | nil, Accounts.Person.t()) :: Accounts.Person.t() | nil
  def replaced_person(%Scope{person: %Accounts.Person{id: id} = signed_in}, %Accounts.Person{
        id: other
      })
      when id != other,
      do: signed_in

  def replaced_person(_scope, _person), do: nil

  defp pending_sign_in(conn),
    do:
      EhosWeb.SignInController.pending_sign_in(
        get_session(conn, :person_return_to),
        get_session(conn, :sign_in)
      )

  # D-89: a log-in by password, made for a sign-in in progress, says so, once, for the one request
  # it returns to: the terminal is given a code only for a password typed for that request. A
  # mailed link names no client, so it never counts.
  # The moment in microseconds too, to compare with a later signing-out of the person's terminals.
  defp signed_in_for(conn, %{client_id: client_id}, "/oauth/authorize/continue?" <> query) do
    now = Ehos.Clock.current().utc_now()

    put_session(conn, :signed_in_for, %{
      "client_id" => client_id,
      "request" => request_digest(query),
      "at" => DateTime.to_unix(now),
      "at_us" => DateTime.to_unix(now, :microsecond)
    })
  end

  defp signed_in_for(conn, _pending, _return_to), do: delete_session(conn, :signed_in_for)

  @doc """
  The sign-in in progress that a password typed now is typed for (D-89, D-257): the digest of the
  request a log-in returns to, or `nil` when no sign-in of a client is in progress. The question
  for a second factor compares it with the one when the code is given, so a request begun in
  between does not count the password as typed for it.
  """
  @spec password_typed_for(Plug.Conn.t()) :: String.t() | nil
  def password_typed_for(conn) do
    case {pending_sign_in(conn), get_session(conn, :person_return_to)} do
      {%{}, "/oauth/authorize/continue?" <> query} -> request_digest(query)
      _none -> nil
    end
  end

  @doc """
  The digest a log-in made for a sign-in keeps of the request it returns to (D-89), compared with
  the authorization request that follows: the same query, as the continue page sends it again.
  """
  @spec request_digest(String.t()) :: String.t()
  def request_digest(query),
    do: :sha256 |> :crypto.hash(query) |> Base.url_encode64(padding: false)

  # Where a log-in returns: the session's path, unless it is an application's sign-in that is no
  # longer in progress, which a later log-in for the console does not follow (#178).
  defp return_to(conn) do
    return_to = get_session(conn, :person_return_to)

    cond do
      is_nil(EhosWeb.SignInController.returning_client(return_to)) ->
        return_to

      EhosWeb.SignInController.pending_sign_in(return_to, get_session(conn, :sign_in)) ->
        return_to

      true ->
        nil
    end
  end

  @doc """
  Logs the person out, and ends what this browser's session signed in to through EHOS: every
  application's refresh tokens of it (D-64, *Signing out*). Redirects to `/`, or as `redirect`
  says (`to:` a path, `external:` a client's post-logout address).

  It clears all session data for safety. See renew_session.
  """
  @spec log_out_person(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def log_out_person(conn, redirect \\ [to: ~p"/"]) do
    conn
    |> sign_out_person()
    |> redirect(redirect)
  end

  @doc """
  Logs the person out and keeps the sign-in to an application in progress, for someone else to
  sign in and go on to it (#179): back to the login page with it, from now, so that whoever signs
  in next has the whole while. `request`, the authorization request a refusal named (#830), is
  begun again so instead, whoever is signed in: the sign-in it was having ended when it was
  refused. `:none` when there is no sign-in to keep, or nobody is logged in to keep one in
  progress: the caller logs out as always, and a session without a person cannot keep a sign-in
  alive.
  """
  @spec log_out_person_for_sign_in(Plug.Conn.t(), term()) :: {:ok, Plug.Conn.t()} | :none
  def log_out_person_for_sign_in(conn, request \\ nil) do
    case sign_in_to_keep(conn, request) do
      {return_to, sign_in} ->
        {:ok,
         conn
         |> sign_out_person()
         |> put_session(:person_return_to, return_to)
         |> put_session(:sign_in, Map.put(sign_in, "at", Ehos.Clock.unix_now()))
         |> redirect(to: ~p"/people/log-in")}

      _none ->
        :none
    end
  end

  # A request named is begun again whoever is signed in, as the authorization endpoint would begin
  # it; one that is not a request it would keep leaves the sign-in in progress as it is.
  defp sign_in_to_keep(conn, request) do
    case EhosWeb.SignInController.sign_in_return(request) do
      {:ok, return_to, client_id} ->
        {return_to, %{"client_id" => client_id, "why" => "required"}}

      :error ->
        in_progress(conn)
    end
  end

  # Someone signed in, not a token alone: one revoked stays in the session but signs in no one.
  defp in_progress(conn) do
    return_to = get_session(conn, :person_return_to)
    sign_in = get_session(conn, :sign_in)

    if conn.assigns[:current_scope] && conn.assigns.current_scope.person &&
         EhosWeb.SignInController.pending_sign_in(return_to, sign_in),
       do: {return_to, sign_in}
  end

  @doc """
  What `log_out_person/2` does before it redirects: the session's token deleted, what it signed in
  to through EHOS ended, its live views disconnected, and the session cleared.
  """
  @spec sign_out_person(Plug.Conn.t()) :: Plug.Conn.t()
  def sign_out_person(conn) do
    person_token = get_session(conn, :person_token)

    {:ok, ended} =
      if person_token, do: Ehos.SignIn.end_console_session(person_token), else: {:ok, []}

    :ok = disconnect_pages(conn, ended)

    conn
    |> renew_session(nil)
    |> delete_resp_cookie(remember_me_cookie(), remember_me_options())
    |> assign(:current_scope, nil)
  end

  @doc """
  Authenticates the person by looking into the session and remember me token.

  Will reissue the session token if it is older than the configured age, with the time of its
  sign-in and its factors (D-257).
  """
  @spec fetch_current_scope_for_person(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def fetch_current_scope_for_person(conn, _opts) do
    case ensure_person_token(conn) do
      {token, conn} -> scope_of_token(conn, token)
      nil -> assign(conn, :current_scope, Scope.for_person(nil))
    end
  end

  # The conn is the one `ensure_person_token/1` gave, which holds a remembered token in the session:
  # the page that adds a second factor reads it there.
  defp scope_of_token(conn, token) do
    case person_or_due(token) do
      {person, token_inserted_at} ->
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> maybe_reissue_person_session_token(token, token_inserted_at)

      :second_factor_due ->
        conn
        |> assign(:current_scope, Scope.for_person(nil))
        |> assign(:second_factor_due, true)

      nil ->
        assign(conn, :current_scope, Scope.for_person(nil))
    end
  end

  # D-257 (#2952): a session without a second factor, once the requirement is in force, is no
  # session but for the page that adds a factor.
  defp person_or_due(token) do
    with nil <- Accounts.get_person_by_session_token(token) do
      if Accounts.get_person_to_add_second_factor(token), do: :second_factor_due
    end
  end

  @doc """
  Whether the browser brings the token of a session, in the session or in the cookie that
  remembers a person. EHOS signed both; whether the session still lives is not looked up.
  """
  @spec brings_session?(Plug.Conn.t()) :: boolean()
  def brings_session?(conn) do
    get_session(conn, :person_token) != nil or
      is_binary(fetch_cookies(conn, signed: [remember_me_cookie()]).cookies[remember_me_cookie()])
  end

  defp ensure_person_token(conn) do
    if token = get_session(conn, :person_token) do
      {token, conn}
    else
      conn = fetch_cookies(conn, signed: [remember_me_cookie()])

      if token = conn.cookies[remember_me_cookie()] do
        {token, conn |> put_token_in_session(token) |> put_session(:person_remember_me, true)}
      else
        nil
      end
    end
  end

  # Reissue the session token if it is older than the configured reissue age.
  defp maybe_reissue_person_session_token(conn, token, token_inserted_at) do
    token_age = DateTime.diff(Ehos.Clock.current().utc_now(), token_inserted_at, :day)

    with true <- token_age >= @session_reissue_age_in_days,
         {:ok, reissued} <- Accounts.reissue_person_session_token(token) do
      put_reissued_token(conn, reissued)
    else
      _not_reissued -> conn
    end
  end

  @doc """
  Puts `token`, which reissues the request's session, in the browser's session, and in the cookie
  that remembers the person when they chose to stay signed in (D-257). The session's other data
  stays, as the session is the same.
  """
  @spec put_reissued_token(Plug.Conn.t(), binary()) :: Plug.Conn.t()
  def put_reissued_token(conn, token) do
    conn = put_token_in_session(conn, token)

    if get_session(conn, :person_remember_me),
      do: write_remember_me_cookie(conn, token),
      else: conn
  end

  # This function creates the token of a new session, for a sign-in just made, and stores it
  # safely in the session and cookies (D-257); a reissue is put_reissued_token/2.
  #
  # The session is renewed, rather than kept, when the browser held another person's or none,
  # to avoid fixation attacks. See the renew_session function to customize this behaviour.
  defp start_session(conn, %Authentication{person: person} = authentication, params, method) do
    previous = get_session(conn, :person_token)
    signed_in = conn.assigns[:current_scope] && conn.assigns.current_scope.person
    same_person = signed_in && signed_in.id == person.id

    # D-64: a session signed in to again by its person keeps what it signed in to through EHOS.
    sign_in_sid = if same_person, do: Accounts.session_sign_in_sid(previous)

    with {:ok, token} <-
           Accounts.generate_person_session_token(authentication, sign_in_sid, method) do
      # One left for another person ends, as if signed out, once the new one has started.
      _ = if signed_in && previous && !same_person, do: end_previous_session(conn, previous)
      # #832: "stay logged in" is kept only for the person who chose it: their own session signed
      # in to again. Anyone else's, live or not, goes with their session.
      remember_me = if same_person, do: get_session(conn, :person_remember_me)

      {:ok,
       conn
       |> renew_session(person)
       |> put_token_in_session(token)
       |> forget_remember_me(same_person)
       |> maybe_write_remember_me_cookie(token, params, remember_me)}
    end
  end

  defp forget_remember_me(conn, true), do: conn

  defp forget_remember_me(conn, _other),
    do: delete_resp_cookie(conn, remember_me_cookie(), remember_me_options())

  # The previous person's session, signed out as log_out_person/2 would: what it signed in to
  # ended, its tokens deleted, its live views disconnected.
  defp end_previous_session(conn, token) do
    {:ok, ended} = Ehos.SignIn.end_console_session(token)
    disconnect_pages(conn, ended)
  end

  # #2819: every page of the sign-in, also one opened with a token a reissue has replaced since,
  # and the pages the browser's session names.
  defp disconnect_pages(conn, ended) do
    [get_session(conn, :live_socket_id) | Enum.flat_map(ended, &topics/1)]
    |> broadcast_disconnect()
  end

  # Do not renew session if the person is already logged in
  # to prevent CSRF errors or data being lost in tabs that are still open
  defp renew_session(conn, person) when conn.assigns.current_scope.person.id == person.id do
    conn
  end

  # This function renews the session ID and erases the whole
  # session to avoid fixation attacks. If there is any data
  # in the session you may want to preserve after log in/log out,
  # you must explicitly fetch the session data before clearing
  # and then immediately set it after clearing, for example:
  #
  #     defp renew_session(conn, _person) do
  #       delete_csrf_token()
  #       preferred_locale = get_session(conn, :preferred_locale)
  #
  #       conn
  #       |> configure_session(renew: true)
  #       |> clear_session()
  #       |> put_session(:preferred_locale, preferred_locale)
  #     end
  #
  defp renew_session(conn, _person) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}, _),
    do: write_remember_me_cookie(conn, token)

  defp maybe_write_remember_me_cookie(conn, token, _params, true),
    do: write_remember_me_cookie(conn, token)

  defp maybe_write_remember_me_cookie(conn, _token, _params, _), do: conn

  defp write_remember_me_cookie(conn, token) do
    conn
    |> put_session(:person_remember_me, true)
    |> put_resp_cookie(remember_me_cookie(), token, remember_me_options())
  end

  # The name of the cookie that remembers a person: with the `__Host-` prefix when the console's
  # public address is HTTPS (D-158, `EhosWeb.Endpoint.cookie_name/2`).
  defp remember_me_cookie,
    do: EhosWeb.Endpoint.cookie_name("ehos_web_person_remember_me", EhosWeb.Endpoint.https?())

  # `Secure` whenever the console's address is HTTPS, as its `__Host-` prefix needs, also when TLS
  # ends at a proxy in front and the request reaches EHOS over plain HTTP.
  defp remember_me_options,
    do: Keyword.put(@remember_me_options, :secure, EhosWeb.Endpoint.https?())

  # #2819: a page is named by its sign-in, which a reissue keeps, so that the end of the sign-in
  # reaches every page of it. A session that names no sign-in is named by its token.
  defp put_token_in_session(conn, token) do
    topic =
      case Accounts.session_sign_in_sid(token) do
        nil -> token_topic(token)
        sign_in_sid -> sign_in_topic(sign_in_sid)
      end

    conn
    |> put_session(:person_token, token)
    |> put_session(:live_socket_id, topic)
  end

  @doc """
  Disconnects the open pages of the given tokens' sessions: every page of each token's sign-in,
  and the pages named by the token itself.
  """
  @spec disconnect_sessions([Ehos.Accounts.PersonToken.t()]) :: :ok
  def disconnect_sessions(tokens) do
    tokens |> Enum.flat_map(&topics/1) |> broadcast_disconnect()
  end

  # The topics a page of a session's token may listen on: its sign-in's, and its token's, as pages
  # opened before pages were named by their sign-in were named.
  # Both keys are required: a row without its sign-in would miss that sign-in's pages.
  defp topics(%{token: token, sign_in_sid: nil}), do: [token_topic(token)]

  defp topics(%{token: token, sign_in_sid: sign_in_sid}),
    do: [token_topic(token), sign_in_topic(sign_in_sid)]

  defp broadcast_disconnect(topics) do
    topics
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.each(&EhosWeb.Endpoint.broadcast(&1, "disconnect", %{}))
  end

  defp token_topic(token), do: "people_sessions:#{Base.url_encode64(token)}"
  defp sign_in_topic(sign_in_sid), do: "people_sessions:sign_in:#{sign_in_sid}"

  @doc """
  Records a magic link refused, whether it was opened or posted to sign in (D-39, D-46): as
  `invalid_link`, naming the person it was sent to while its token is kept, as an expired one's
  is. Nothing names who presented it. `method` is `"invitation"` or `"reset"` for an invitation
  or reset link posted with a password (D-163).
  """
  @spec refused_link(term(), String.t()) :: Audit.Event.t()
  def refused_link(token, method \\ "magic_link") do
    Audit.refused(nil, "session.sign_in", :invalid_link,
      subject_id: Accounts.magic_link_person_id(token),
      details: %{"method" => method}
    )
  end

  @doc """
  Handles mounting and authenticating the current_scope in LiveViews.

  ## `on_mount` arguments

    * `:require_authenticated` - Authenticates the person from the session,
      and assigns the current_scope to socket assigns based
      on person_token.
      Redirects to login page if there's no logged person.

  ## Examples

  Use the `on_mount` lifecycle macro in LiveViews to authenticate the
  `current_scope`:

      defmodule EhosWeb.PageLive do
        use EhosWeb, :live_view

        on_mount {EhosWeb.PersonAuth, :require_authenticated}
        ...
      end

  Or use the `live_session` of your router to invoke the on_mount callback:

      live_session :authenticated, on_mount: [{EhosWeb.PersonAuth, :require_authenticated}] do
        live "/profile", ProfileLive, :index
      end
  """
  @spec on_mount(
          :require_authenticated
          | :require_authenticated_or_second_factor_due
          | :require_sudo_mode,
          map() | :not_mounted_at_router,
          map(),
          Phoenix.LiveView.Socket.t()
        ) :: {:cont | :halt, Phoenix.LiveView.Socket.t()}
  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    cond do
      socket.assigns.current_scope && socket.assigns.current_scope.person ->
        {:cont, close_at_session_end(socket, session["person_token"])}

      Accounts.get_person_to_add_second_factor(session["person_token"]) ->
        {:halt, to_second_factor(socket)}

      true ->
        socket =
          socket
          |> Phoenix.LiveView.put_flash(:error, "Sign in to open this page.")
          |> Phoenix.LiveView.redirect(to: ~p"/people/log-in")

        {:halt, socket}
    end
  end

  # D-257 (#2952): the page that adds a second factor opens for a person signed in, and for a
  # session that the requirement leaves no other page, whose scope it names with `second_factor_due`.
  def on_mount(:require_authenticated_or_second_factor_due, params, session, socket) do
    case Accounts.get_person_to_add_second_factor(session["person_token"]) do
      nil ->
        on_mount(
          :require_authenticated,
          params,
          session,
          Phoenix.Component.assign(socket, :second_factor_due, false)
        )

      person ->
        {:cont,
         socket
         |> Phoenix.Component.assign(:current_scope, Scope.for_person(person))
         |> Phoenix.Component.assign(:second_factor_due, true)
         |> close_at_session_end(session["person_token"])}
    end
  end

  def on_mount(:require_sudo_mode, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Accounts.sudo_mode?(socket.assigns.current_scope.person, -10) do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(:error, "You must re-authenticate to access this page.")
        |> Phoenix.LiveView.redirect(to: ~p"/people/reauthenticate")

      {:halt, socket}
    end
  end

  # D-257: an open page closes when its session ends by its age: at the end it reads at its mount,
  # it reads the end again, and goes to the log-in page once the session is not live.
  # A change of the requirement of a second factor reads the end again: a day set while the page is
  # open, today's included, closes it at that day (#2952).
  defp close_at_session_end(socket, token) do
    if Phoenix.LiveView.connected?(socket) do
      Process.put(
        {__MODULE__, :session_check_ms},
        session_check_ms(socket.assigns[:current_scope])
      )

      check_session_end_at(Accounts.session_ends_at(token), token)
      :ok = Ehos.RequiredSecondFactor.subscribe()

      Phoenix.LiveView.attach_hook(socket, :session_end, :handle_info, fn
        {__MODULE__, :session_end, ^token}, socket -> {:halt, session_end(socket, token)}
        {Ehos.RequiredSecondFactor, :changed}, socket -> {:halt, session_end(socket, token)}
        _other, socket -> {:cont, socket}
      end)
    else
      socket
    end
  end

  defp session_end(socket, token) do
    case Accounts.session_ends_at(token) do
      nil ->
        session_ended(socket, token)

      ends_at ->
        check_session_end_at(ends_at, token)
        socket
    end
  end

  # D-257 (#2952): a session that the requirement of a second factor ended goes to the page that
  # adds one; that page stays open until the session ends by its age or is signed out. Any other
  # ended session goes to the log-in page.
  defp session_ended(socket, token) do
    case {Accounts.due_session_ends_at(token), socket.assigns[:second_factor_due] == true} do
      {nil, _page} ->
        socket
        |> Phoenix.LiveView.put_flash(:error, "Your sign-in has expired. Sign in again.")
        |> Phoenix.LiveView.redirect(to: ~p"/people/log-in")

      {ends_at, true = _page} ->
        check_session_end_at(ends_at, token)
        socket

      {_ends_at, false = _page} ->
        to_second_factor(socket)
    end
  end

  defp to_second_factor(socket) do
    socket
    |> Phoenix.LiveView.put_flash(:error, second_factor_due_message())
    |> Phoenix.LiveView.redirect(to: ~p"/account/second-factor")
  end

  # A session that is not live is checked at once, and closes the page. The wait is rounded up, so
  # the check does not come in the millisecond before the end and find the session still live.
  #
  # A page keeps one check: a new one, as after a change of the requirement, takes the place of the
  # one pending. The page's process is the LiveView's alone, so its dictionary holds the timer and
  # the longest wait, which `close_at_session_end/2` sets at mount.
  defp check_session_end_at(ends_at, token) do
    longest = Process.get({__MODULE__, :session_check_ms}, @max_session_check_ms)
    wait = ends_at |> wait_ms() |> max(0) |> min(longest)

    _cancelled =
      with ref when is_reference(ref) <- Process.get({__MODULE__, :session_check}),
           do: Process.cancel_timer(ref)

    Process.put(
      {__MODULE__, :session_check},
      Process.send_after(self(), {__MODULE__, :session_end, token}, wait)
    )
  end

  defp session_check_ms(%Scope{person: %{factors: %Factors{} = factors}}),
    do: if(Factors.count(factors) == 1, do: @one_factor_check_ms, else: @max_session_check_ms)

  defp session_check_ms(_scope), do: @max_session_check_ms

  defp wait_ms(nil), do: 0

  defp wait_ms(ends_at),
    do: DateTime.diff(ends_at, Ehos.Clock.current().utc_now(), :millisecond) + 1

  defp mount_current_scope(socket, session) do
    Phoenix.Component.assign_new(socket, :current_scope, fn ->
      {person, _} =
        if person_token = session["person_token"] do
          Accounts.get_person_by_session_token(person_token)
        end || {nil, nil}

      Scope.for_person(person)
    end)
  end

  @doc "Returns the path to redirect to after log in."
  @spec signed_in_path(Plug.Conn.t()) :: String.t()
  # the person was already logged in, redirect to settings
  def signed_in_path(%Plug.Conn{assigns: %{current_scope: %Scope{person: %Accounts.Person{}}}}) do
    ~p"/account/profile"
  end

  def signed_in_path(_), do: ~p"/"

  @doc """
  Plug for routes that require the person to be authenticated.
  """
  @spec require_authenticated_person(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def require_authenticated_person(conn, _opts) do
    cond do
      conn.assigns.current_scope && conn.assigns.current_scope.person ->
        conn

      conn.assigns[:second_factor_due] ->
        conn
        |> put_flash(:error, second_factor_due_message())
        |> redirect(to: ~p"/account/second-factor")
        |> halt()

      true ->
        conn
        |> put_flash(:error, "Sign in to open this page.")
        |> maybe_store_return_to()
        |> redirect(to: ~p"/people/log-in")
        |> halt()
    end
  end

  @doc """
  Plug for the page that adds a second factor and its mailed link (D-257): a person signed in, or
  a session that the requirement of a second factor leaves no other page.
  """
  @spec require_authenticated_person_or_second_factor_due(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def require_authenticated_person_or_second_factor_due(conn, opts) do
    if conn.assigns[:second_factor_due],
      do: conn,
      else: require_authenticated_person(conn, opts)
  end

  @doc "What a page says to a person whom the requirement of a second factor sends to add one."
  @spec second_factor_due_message() :: String.t()
  def second_factor_due_message,
    do: "EHOS requires two-factor authentication (2FA) of everyone now. Set it up to go on."

  # D-214: a console page asked for supersedes an assistant's consent still asked, as a sign-in begun
  # at the authorization endpoint does, and a path longer than a client's request is not kept: the
  # two together could pass the session cookie's 4 KB. The person signs in to the console's start.
  defp maybe_store_return_to(%{method: "GET"} = conn) do
    path = current_path(conn)
    conn = delete_session(conn, :consent_for)

    if byte_size(path) <= EhosWeb.SignInController.max_request_bytes(),
      do: put_session(conn, :person_return_to, path),
      else: delete_session(conn, :person_return_to)
  end

  defp maybe_store_return_to(conn), do: conn
end

defmodule EhosWeb.PersonAuthTest do
  use EhosWeb.ConnCase, async: true

  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, PersonToken, Scope}
  alias EhosWeb.PersonAuth
  alias Phoenix.LiveView

  import Ehos.AccountsFixtures
  import Hammox, only: [stub: 3]
  import Phoenix.LiveViewTest

  @remember_me_cookie "_ehos_web_person_remember_me"
  @remember_me_cookie_max_age 60 * 60 * 24 * 14

  setup %{conn: conn} do
    conn =
      conn
      |> Map.replace!(:secret_key_base, EhosWeb.Endpoint.config(:secret_key_base))
      |> init_test_session(%{})

    %{person: %{person_fixture() | authenticated_at: DateTime.utc_now(:second)}, conn: conn}
  end

  describe "logging a person in" do
    test "stores the person token in the session", %{conn: conn, person: person} do
      conn = PersonAuth.log_in_person(conn, Accounts.authenticated(person, :password))
      assert token = get_session(conn, :person_token)
      sign_in_sid = Accounts.session_sign_in_sid(token)
      assert get_session(conn, :live_socket_id) == "people_sessions:sign_in:#{sign_in_sid}"
      assert redirected_to(conn) == ~p"/"
      assert Accounts.get_person_by_session_token(token)
    end

    test "clears everything previously stored in the session", %{conn: conn, person: person} do
      conn =
        conn
        |> put_session(:to_be_removed, "value")
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      refute get_session(conn, :to_be_removed)
    end

    test "keeps session when re-authenticating", %{conn: conn, person: person} do
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> put_session(:to_be_removed, "value")
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert get_session(conn, :to_be_removed)
    end

    test "clears session when person does not match when re-authenticating", %{
      conn: conn,
      person: person
    } do
      other_person = person_fixture()

      conn =
        conn
        |> assign(:current_scope, Scope.for_person(other_person))
        |> put_session(:to_be_removed, "value")
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      refute get_session(conn, :to_be_removed)
    end

    test "redirects to the configured path", %{conn: conn, person: person} do
      conn =
        conn
        |> put_session(:person_return_to, "/hello")
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert redirected_to(conn) == "/hello"
    end

    # #178: an application's sign-in left long ago does not take a later log-in to it.
    test "follows an application's sign-in only while it is in progress", %{
      conn: conn,
      person: person
    } do
      return_to = "/oauth/authorize/continue?client_id=a%2Fb&state=s"
      now = System.os_time(:second)

      log_in = fn at ->
        conn
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, %{"client_id" => "a/b", "why" => "again", "at" => at})
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))
        |> redirected_to()
      end

      # A link asked for up to 15 minutes late, and followed in its 15 minutes, goes on to it.
      assert log_in.(now - 29 * 60) == return_to
      assert log_in.(now - 31 * 60) == ~p"/"

      without =
        conn
        |> put_session(:person_return_to, return_to)
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert redirected_to(without) == ~p"/"
    end

    test "clears the return-to path from the session after logging in", %{
      conn: conn,
      person: person
    } do
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> put_session(:person_return_to, "/hello")
        |> put_session(:sign_in, %{"client_id" => "a/b", "why" => "again", "at" => 0})
        |> put_session(:sign_in_why, "again")
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert redirected_to(conn) == "/hello"
      refute get_session(conn, :person_return_to)
      refute get_session(conn, :sign_in)
      refute get_session(conn, :sign_in_why)
    end

    test "writes a cookie if remember_me is configured", %{conn: conn, person: person} do
      conn =
        conn
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{
          "remember_me" => "true"
        })

      assert get_session(conn, :person_token) == conn.cookies[@remember_me_cookie]
      assert get_session(conn, :person_remember_me) == true

      assert %{value: signed_token, max_age: max_age} = conn.resp_cookies[@remember_me_cookie]
      assert signed_token != get_session(conn, :person_token)
      assert max_age == @remember_me_cookie_max_age
    end

    # #1200: the console's address is plain HTTP in tests, where a browser refuses the __Host- prefix
    # and a Secure cookie, so the cookie has neither; test/cluster/tls_test.exs shows both over HTTPS.
    test "writes the cookie without the __Host- prefix and not Secure on a plain-HTTP address", %{
      conn: conn,
      person: person
    } do
      conn =
        conn
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{
          "remember_me" => "true"
        })

      assert [@remember_me_cookie] =
               conn.resp_cookies |> Map.keys() |> Enum.filter(&(&1 =~ "remember_me"))

      assert conn.resp_cookies[@remember_me_cookie][:secure] == false
      refute Map.has_key?(conn.resp_cookies[@remember_me_cookie], :domain)
    end

    test "redirects to settings when person is already logged in", %{conn: conn, person: person} do
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert redirected_to(conn) == ~p"/account/profile"
    end

    # #832: whoever logs in over another person's session is not sent to that person's settings.
    test "goes home when someone else was logged in", %{conn: conn, person: person} do
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person_fixture()))
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      assert redirected_to(conn) == ~p"/"
    end

    # #832: "stay logged in" was the previous person's choice.
    test "keeps no remember_me of someone else's session", %{conn: conn, person: person} do
      previous = person_fixture()
      previous_token = Ehos.AccountsFixtures.person_session_token(previous)

      conn =
        conn
        |> put_session(:person_token, previous_token)
        |> put_session(:person_remember_me, true)
        |> assign(:current_scope, Scope.for_person(previous))
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      refute get_session(conn, :person_remember_me)
      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
    end

    # #832: a session whose person's token has ended keeps their choice in the session alone.
    test "keeps no remember_me of a session whose person is gone", %{conn: conn, person: person} do
      conn =
        conn
        |> put_session(:person_remember_me, true)
        |> assign(:current_scope, nil)
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password))

      refute get_session(conn, :person_remember_me)
    end

    test "writes a cookie if remember_me was set in previous session", %{
      conn: conn,
      person: person
    } do
      conn =
        conn
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{
          "remember_me" => "true"
        })

      assert get_session(conn, :person_token) == conn.cookies[@remember_me_cookie]
      assert get_session(conn, :person_remember_me) == true

      conn =
        conn
        |> recycle()
        |> Map.replace!(:secret_key_base, EhosWeb.Endpoint.config(:secret_key_base))
        |> fetch_cookies()
        |> init_test_session(%{person_remember_me: true})

      # the conn is already logged in and has the remember_me cookie set,
      # now we log in again and even without explicitly setting remember_me,
      # the cookie should be set again. #832: as fetch_current_scope_for_person leaves it, signed
      # in as that person.
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{})

      assert %{value: signed_token, max_age: max_age} = conn.resp_cookies[@remember_me_cookie]
      assert signed_token != get_session(conn, :person_token)
      assert max_age == @remember_me_cookie_max_age
      assert get_session(conn, :person_remember_me) == true
    end
  end

  describe "a sign-in that a change outruns (#2823)" do
    test "a password changed after the check starts no session", %{conn: conn, person: person} do
      checked = Accounts.authenticated(set_password(person), :password)
      _changed = set_password(person)

      assert Accounts.generate_person_session_token(checked, nil, "password") ==
               {:error, :changed}

      conn = PersonAuth.log_in_person(conn, checked)

      assert redirected_to(conn) == ~p"/people/log-in"
      refute get_session(conn, :person_token)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "EHOS did not sign you in. Your account changed meanwhile. Sign in again."

      # D-39: each refusal is recorded, and no sign-in that did not start.
      rows = Ehos.Repo.all_by(Ehos.Audit.Event, action: "session.sign_in")

      assert Enum.map(rows, &{&1.outcome, &1.reason, &1.subject_id}) ==
               [{:refused, "changed", person.id}, {:refused, "changed", person.id}]
    end

    test "a person disabled after the check gets no session", %{person: person} do
      checked = Accounts.authenticated(person, :mailbox)

      _disabled =
        person
        |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
        |> Ehos.Repo.update!()

      assert Accounts.generate_person_session_token(checked, nil, "password") ==
               {:error, :changed}
    end

    test "a sign-in with the password as it is starts a session", %{person: person} do
      checked = Accounts.authenticated(set_password(person), :password)

      assert {:ok, token} = Accounts.generate_person_session_token(checked, nil, "password")
      assert {%{id: id}, _inserted_at} = Accounts.get_person_by_session_token(token)
      assert id == person.id
    end
  end

  describe "the open pages of a sign-in (#2819)" do
    test "a sign-out disconnects a page opened before a reissue", %{conn: conn, person: person} do
      signed_in = DateTime.add(DateTime.utc_now(:second), -8, :day)
      mock_now(signed_in)
      conn = PersonAuth.log_in_person(conn, Accounts.authenticated(person, :password))
      first_page = get_session(conn, :live_socket_id)
      EhosWeb.Endpoint.subscribe(first_page)
      # A page opened before pages were named by their sign-in listens on its token's topic.
      before_pages_had_names =
        "people_sessions:#{Base.url_encode64(get_session(conn, :person_token))}"

      EhosWeb.Endpoint.subscribe(before_pages_had_names)

      mock_now(DateTime.add(signed_in, 8, :day))
      {:ok, reissued} = Accounts.reissue_person_session_token(get_session(conn, :person_token))

      conn
      |> recycle_session()
      |> PersonAuth.put_reissued_token(reissued)
      |> PersonAuth.log_out_person()

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect", topic: ^first_page}

      assert_receive %Phoenix.Socket.Broadcast{
        event: "disconnect",
        topic: ^before_pages_had_names
      }
    end

    test "disconnects the pages of each token's sign-in" do
      EhosWeb.Endpoint.subscribe("people_sessions:sign_in:a-sign-in")

      PersonAuth.disconnect_sessions([%PersonToken{token: "token1", sign_in_sid: "a-sign-in"}])

      assert_receive %Phoenix.Socket.Broadcast{
        event: "disconnect",
        topic: "people_sessions:sign_in:a-sign-in"
      }
    end
  end

  describe "logging a person out" do
    test "erases session and cookies", %{conn: conn, person: person} do
      mock_now(person.authenticated_at)
      person_token = Ehos.AccountsFixtures.person_session_token(person)
      mock_now(DateTime.add(person.authenticated_at, 1, :minute))

      conn =
        conn
        |> put_session(:person_token, person_token)
        |> put_req_cookie(@remember_me_cookie, person_token)
        |> fetch_cookies()
        |> PersonAuth.log_out_person()

      refute get_session(conn, :person_token)
      refute conn.cookies[@remember_me_cookie]
      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
      assert redirected_to(conn) == ~p"/"
      refute Accounts.get_person_by_session_token(person_token)
    end

    test "broadcasts to the given live_socket_id", %{conn: conn} do
      live_socket_id = "people_sessions:abcdef-token"
      EhosWeb.Endpoint.subscribe(live_socket_id)

      conn
      |> put_session(:live_socket_id, live_socket_id)
      |> PersonAuth.log_out_person()

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect", topic: ^live_socket_id}
    end

    test "logs out someone already logged out", %{conn: conn} do
      conn = conn |> fetch_cookies() |> PersonAuth.log_out_person()
      refute get_session(conn, :person_token)
      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
      assert redirected_to(conn) == ~p"/"
    end
  end

  describe "finding the person of a request" do
    test "authenticates person from session", %{conn: conn, person: person} do
      mock_now(person.authenticated_at)
      person_token = Ehos.AccountsFixtures.person_session_token(person)
      mock_now(DateTime.add(person.authenticated_at, 1, :minute))

      conn =
        conn
        |> put_session(:person_token, person_token)
        |> PersonAuth.fetch_current_scope_for_person([])

      assert conn.assigns.current_scope.person.id == person.id
      assert conn.assigns.current_scope.person.authenticated_at == person.authenticated_at
      assert get_session(conn, :person_token) == person_token
    end

    test "authenticates person from cookies", %{conn: conn, person: person} do
      mock_now(person.authenticated_at)

      logged_in_conn =
        conn
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{
          "remember_me" => "true"
        })

      mock_now(DateTime.add(person.authenticated_at, 1, :minute))
      person_token = logged_in_conn.cookies[@remember_me_cookie]
      %{value: signed_token} = logged_in_conn.resp_cookies[@remember_me_cookie]

      conn =
        conn
        |> put_req_cookie(@remember_me_cookie, signed_token)
        |> PersonAuth.fetch_current_scope_for_person([])

      assert conn.assigns.current_scope.person.id == person.id
      assert conn.assigns.current_scope.person.authenticated_at == person.authenticated_at
      assert get_session(conn, :person_token) == person_token
      assert get_session(conn, :person_remember_me)

      assert get_session(conn, :live_socket_id) ==
               "people_sessions:sign_in:#{Accounts.session_sign_in_sid(person_token)}"
    end

    test "does not authenticate if data is missing", %{conn: conn, person: person} do
      _ = Ehos.AccountsFixtures.person_session_token(person)
      conn = PersonAuth.fetch_current_scope_for_person(conn, [])
      refute get_session(conn, :person_token)
      refute conn.assigns.current_scope
    end

    test "reissues a new token after a few days and refreshes cookie", %{
      conn: conn,
      person: person
    } do
      logged_in_conn =
        conn
        |> fetch_cookies()
        |> PersonAuth.log_in_person(Accounts.authenticated(person, :password), %{
          "remember_me" => "true"
        })

      token = logged_in_conn.cookies[@remember_me_cookie]
      %{value: signed_token} = logged_in_conn.resp_cookies[@remember_me_cookie]

      offset_person_token(token, -10, :day)
      {person, _} = Accounts.get_person_by_session_token(token)

      conn =
        conn
        |> put_session(:person_token, token)
        |> put_session(:person_remember_me, true)
        |> put_req_cookie(@remember_me_cookie, signed_token)
        |> PersonAuth.fetch_current_scope_for_person([])

      assert conn.assigns.current_scope.person.id == person.id
      assert conn.assigns.current_scope.person.authenticated_at == person.authenticated_at
      assert new_token = get_session(conn, :person_token)
      assert new_token != token
      assert %{value: new_signed_token, max_age: max_age} = conn.resp_cookies[@remember_me_cookie]
      assert new_signed_token != signed_token
      assert max_age == @remember_me_cookie_max_age
    end
  end

  describe "the end of a session" do
    @describetag evidence: "D-257"

    test "a session reissued on day 8 is refused on day 15, and its open page closes", %{
      person: person
    } do
      signed_in = DateTime.add(DateTime.utc_now(:second), -30, :day)
      mock_now(signed_in)

      token = Ehos.AccountsFixtures.person_session_token(person)
      browser = log_in_with(token)

      mock_now(DateTime.add(signed_in, 8, :day))
      on_day_8 = get(browser, ~p"/account/profile/theme")
      assert html_response(on_day_8, 200)
      reissued = get_session(on_day_8, :person_token)
      assert reissued != token

      {:ok, page, _html} = on_day_8 |> recycle() |> live(~p"/account/profile/theme")

      mock_now(DateTime.add(signed_in, 15, :day))
      on_day_15 = on_day_8 |> recycle() |> get(~p"/account/profile/theme")
      assert redirected_to(on_day_15) == ~p"/people/log-in"

      # The page's timer for its session's end, which fires on day 14.
      send(page.pid, {PersonAuth, :session_end, reissued})
      assert_redirect(page, ~p"/people/log-in")
    end

    test "a page opened before a reissue stays while the session lasts, where it lasts 30 days",
         %{
           person: person
         } do
      thirty_days = 30 * 24 * 60 * 60

      stub(Ehos.SignIn.SettingsMock, :workload_limits, fn ->
        %{absolute: thirty_days, idle: 3600}
      end)

      signed_in = DateTime.add(DateTime.utc_now(:second), -40, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person)
      browser = log_in_with(token)
      {:ok, page, _html} = live(browser, ~p"/account/profile/theme")

      mock_now(DateTime.add(signed_in, 8, :day))
      assert {:ok, _reissued} = Accounts.reissue_person_session_token(token)

      # The token the page opened with has expired; the session lives on in the reissued one.
      mock_now(DateTime.add(signed_in, 15, :day))
      send(page.pid, {PersonAuth, :session_end, token})
      assert render(page) =~ person.email

      mock_now(DateTime.add(signed_in, thirty_days))
      send(page.pid, {PersonAuth, :session_end, token})
      assert_redirect(page, ~p"/people/log-in")
    end

    test "a page closes at its session's end, though the person signed in again since", %{
      person: person
    } do
      signed_in = DateTime.add(DateTime.utc_now(:second), -20, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person)
      browser = log_in_with(token)
      {:ok, page, _html} = live(browser, ~p"/account/profile/theme")

      # A new sign-in in the same browser keeps the session's sign_in_sid, not its sign-in time.
      mock_now(DateTime.add(signed_in, 13, :day))
      previous = Accounts.session_sign_in_sid(token)

      {:ok, _again} =
        Accounts.generate_person_session_token(
          Accounts.authenticated(person, :password),
          previous,
          "password"
        )

      mock_now(DateTime.add(signed_in, 14, :day))
      send(page.pid, {PersonAuth, :session_end, token})
      assert_redirect(page, ~p"/people/log-in")
    end

    test "an open page closes on its own when its session ends", %{conn: conn, person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)
      ends_at = Accounts.session_ends_at(token)
      # The page opens 200 milliseconds before the session's end, and arms its timer for then.
      mock_now(DateTime.add(ends_at, -200, :millisecond))

      {:ok, page, _html} =
        conn |> put_session(:person_token, token) |> live(~p"/account/profile/theme")

      # When the timer fires, the session's end has passed; nothing but the timer reads it.
      mock_now(DateTime.add(ends_at, 1, :second))
      assert_redirect(page, ~p"/people/log-in", 2_000)
    end

    test "an open page stays while its session lasts", %{conn: conn, person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)

      {:ok, page, _html} =
        conn |> put_session(:person_token, token) |> live(~p"/account/profile/theme")

      send(page.pid, {PersonAuth, :session_end, token})

      assert render(page) =~ person.email
    end

    test "a reissue keeps how the person signed in", %{person: person} do
      signed_in = DateTime.add(DateTime.utc_now(:second), -30, :day)
      mock_now(signed_in)

      browser = person |> Ehos.AccountsFixtures.person_session_token(:mailbox) |> log_in_with()

      mock_now(DateTime.add(signed_in, 8, :day))
      on_day_8 = get(browser, ~p"/account/profile/theme")

      assert {reissued, _inserted_at} =
               on_day_8 |> get_session(:person_token) |> Accounts.get_person_by_session_token()

      assert {reissued.authenticated_at, reissued.factors} ==
               {signed_in, Factors.first_only(:mailbox)}
    end
  end

  describe "a live page that reads the person" do
    setup %{conn: conn} do
      %{conn: PersonAuth.fetch_current_scope_for_person(conn, [])}
    end

    test "assigns current_scope based on a valid person_token", %{conn: conn, person: person} do
      person_token = Ehos.AccountsFixtures.person_session_token(person)
      session = conn |> put_session(:person_token, person_token) |> get_session()

      {:cont, updated_socket} =
        PersonAuth.on_mount(:mount_current_scope, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_scope.person.id == person.id
    end

    test "assigns nil to current_scope assign if there isn't a valid person_token", %{conn: conn} do
      person_token = "invalid_token"
      session = conn |> put_session(:person_token, person_token) |> get_session()

      {:cont, updated_socket} =
        PersonAuth.on_mount(:mount_current_scope, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_scope == nil
    end

    test "assigns nil to current_scope assign if there isn't a person_token", %{conn: conn} do
      session = conn |> get_session()

      {:cont, updated_socket} =
        PersonAuth.on_mount(:mount_current_scope, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_scope == nil
    end
  end

  describe "a live page that needs a person logged in" do
    test "authenticates current_scope based on a valid person_token", %{
      conn: conn,
      person: person
    } do
      person_token = Ehos.AccountsFixtures.person_session_token(person)
      session = conn |> put_session(:person_token, person_token) |> get_session()

      {:cont, updated_socket} =
        PersonAuth.on_mount(:require_authenticated, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_scope.person.id == person.id
    end

    test "redirects to login page if there isn't a valid person_token", %{conn: conn} do
      person_token = "invalid_token"
      session = conn |> put_session(:person_token, person_token) |> get_session()

      socket = %LiveView.Socket{
        endpoint: EhosWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      {:halt, updated_socket} = PersonAuth.on_mount(:require_authenticated, %{}, session, socket)
      assert updated_socket.assigns.current_scope == nil
    end

    test "redirects to login page if there isn't a person_token", %{conn: conn} do
      session = conn |> get_session()

      socket = %LiveView.Socket{
        endpoint: EhosWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      {:halt, updated_socket} = PersonAuth.on_mount(:require_authenticated, %{}, session, socket)
      assert updated_socket.assigns.current_scope == nil
    end
  end

  describe "a live page that needs a recent log-in" do
    test "allows people that have authenticated in the last 10 minutes", %{
      conn: conn,
      person: person
    } do
      person_token = Ehos.AccountsFixtures.person_session_token(person)
      session = conn |> put_session(:person_token, person_token) |> get_session()

      socket = %LiveView.Socket{
        endpoint: EhosWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      assert {:cont, _updated_socket} =
               PersonAuth.on_mount(:require_sudo_mode, %{}, session, socket)
    end

    test "redirects when authentication is too old", %{conn: conn, person: person} do
      eleven_minutes_ago = DateTime.utc_now(:second) |> DateTime.add(-11, :minute)

      {:ok, person_token} =
        Accounts.generate_person_session_token(
          %{Accounts.authenticated(person, :password) | at: eleven_minutes_ago},
          nil,
          "password"
        )

      {person, token_inserted_at} = Accounts.get_person_by_session_token(person_token)
      assert DateTime.compare(token_inserted_at, person.authenticated_at) == :gt
      session = conn |> put_session(:person_token, person_token) |> get_session()

      socket = %LiveView.Socket{
        endpoint: EhosWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      assert {:halt, _updated_socket} =
               PersonAuth.on_mount(:require_sudo_mode, %{}, session, socket)
    end
  end

  describe "a request that needs a person logged in" do
    setup %{conn: conn} do
      %{conn: PersonAuth.fetch_current_scope_for_person(conn, [])}
    end

    test "redirects if person is not authenticated", %{conn: conn} do
      conn = conn |> fetch_flash() |> PersonAuth.require_authenticated_person([])
      assert conn.halted

      assert redirected_to(conn) == ~p"/people/log-in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Sign in to open this page."
    end

    test "stores the path to redirect to on GET", %{conn: conn} do
      halted_conn =
        %{conn | path_info: ["foo"], query_string: ""}
        |> fetch_flash()
        |> PersonAuth.require_authenticated_person([])

      assert halted_conn.halted
      assert get_session(halted_conn, :person_return_to) == "/foo"

      halted_conn =
        %{conn | path_info: ["foo"], query_string: "bar=baz"}
        |> fetch_flash()
        |> PersonAuth.require_authenticated_person([])

      assert halted_conn.halted
      assert get_session(halted_conn, :person_return_to) == "/foo?bar=baz"

      halted_conn =
        %{conn | path_info: ["foo"], query_string: "bar", method: "POST"}
        |> fetch_flash()
        |> PersonAuth.require_authenticated_person([])

      assert halted_conn.halted
      refute get_session(halted_conn, :person_return_to)
    end

    test "a console page opened while a consent page waits drops the consent, and keeps no path too long for the session cookie",
         %{conn: conn} do
      consent = %{
        "query" => String.duplicate("a", 1_536),
        "mark" => %{"client_id" => "mcp-inspector", "request" => String.duplicate("b", 43)}
      }

      opened =
        conn
        |> recycle()
        |> init_test_session(consent_for: consent)
        |> get("/account/profile?" <> String.duplicate("c", 3_000))

      assert redirected_to(opened) == ~p"/people/log-in"
      assert get_session(opened, :consent_for) == nil
      assert get_session(opened, :person_return_to) == nil

      short =
        conn
        |> recycle()
        |> init_test_session(consent_for: consent)
        |> get("/account/profile?tab=email")

      assert get_session(short, :consent_for) == nil
      assert get_session(short, :person_return_to) == "/account/profile?tab=email"
    end

    test "does not redirect if person is authenticated", %{conn: conn, person: person} do
      conn =
        conn
        |> assign(:current_scope, Scope.for_person(person))
        |> PersonAuth.require_authenticated_person([])

      refute conn.halted
      refute conn.status
    end
  end

  describe "ending the live sessions of tokens" do
    test "broadcasts disconnect messages for each token" do
      tokens = [%PersonToken{token: "token1"}, %PersonToken{token: "token2"}]

      for %{token: token} <- tokens do
        EhosWeb.Endpoint.subscribe("people_sessions:#{Base.url_encode64(token)}")
      end

      PersonAuth.disconnect_sessions(tokens)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "disconnect",
        topic: "people_sessions:dG9rZW4x"
      }

      assert_receive %Phoenix.Socket.Broadcast{
        event: "disconnect",
        topic: "people_sessions:dG9rZW4y"
      }
    end
  end

  # The session of `conn`, carried to a new request of the same browser.
  defp recycle_session(conn) do
    session = get_session(conn)

    build_conn()
    |> Map.replace!(:secret_key_base, EhosWeb.Endpoint.config(:secret_key_base))
    |> init_test_session(session)
  end

  # A browser whose session holds `token`, of someone who may open the console (D-131).
  defp log_in_with(token) do
    {person, _inserted_at} = Accounts.get_person_by_session_token(token)
    _ = Ehos.Authority.bind_member(person)
    init_test_session(build_conn(), %{person_token: token})
  end

  defp mock_now(now), do: stub(Ehos.ClockMock, :utc_now, fn -> now end)
end

defmodule EhosWeb.LogInControllerTest do
  use EhosWeb.ConnCase, async: true

  import EhosWeb.PlainPage
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  describe "login page" do
    test "renders login page", %{conn: conn} do
      %{html: html} = open_page(conn, ~p"/people/log-in")

      assert html =~ "Sign in"
      assert html =~ "You need an invitation"
      assert html =~ "Sign in with email"
    end
  end

  describe "person login - magic link" do
    test "sends magic link email when person exists", %{conn: conn} do
      person = person_fixture()

      lv = open_page(conn, ~p"/people/log-in")

      asked = submit(lv, "#login_form_magic", %{"person[email]" => person.email})
      assert redirected_to(asked) == ~p"/people/log-in"
      page = asked |> recycle() |> open_page(~p"/people/log-in")
      assert page_text(page, "#flash-info") =~ "If EHOS knows this email address"
      :ok = Ehos.DataCase.link_requests_done()

      assert Ehos.Repo.get_by!(Ehos.Accounts.PersonToken, person_id: person.id).context ==
               "login"
    end

    test "does not disclose if person is registered", %{conn: conn} do
      lv = open_page(conn, ~p"/people/log-in")

      asked = submit(lv, "#login_form_magic", %{"person[email]" => "idonotexist@example.com"})
      assert redirected_to(asked) == ~p"/people/log-in"
      page = asked |> recycle() |> open_page(~p"/people/log-in")
      assert page_text(page, "#flash-info") =~ "If EHOS knows this email address"
    end
  end

  describe "person login - password" do
    test "asks with its two buttons whether the person stays signed in", %{conn: conn} do
      lv = open_page(conn, ~p"/people/log-in")

      buttons =
        lv.document
        |> LazyHTML.query("#login_form_password button")
        |> Enum.map(&{&1 |> LazyHTML.text() |> String.trim(), LazyHTML.attribute(&1, "value")})

      assert buttons == [{"Sign in →", ["true"]}, {"Sign in only this time", []}]
    end

    test "redirects if person logs in with valid credentials", %{conn: conn} do
      person = person_fixture() |> set_password()

      lv = open_page(conn, ~p"/people/log-in")

      fields = %{"person[email]" => person.email, "person[password]" => valid_person_password()}
      once = submit(lv, "#login_form_password", fields)

      assert redirected_to(once) == ~p"/"
      refute get_session(once, :person_remember_me)

      stays = submit(lv, "#login_form_password", fields, button: "button.btn-primary")

      assert redirected_to(stays) == ~p"/"
      assert get_session(stays, :person_remember_me)
    end

    test "redirects to login page with a flash error if credentials are invalid", %{
      conn: conn
    } do
      lv = open_page(conn, ~p"/people/log-in")

      conn =
        submit(lv, "#login_form_password", %{
          "person[email]" => "test@email.com",
          "person[password]" => "123456"
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "EHOS did not sign you in. The email address or the password is not correct."

      assert redirected_to(conn) == ~p"/people/log-in"
    end
  end

  describe "registration (D-35)" do
    test "there is no public registration page", %{conn: conn} do
      assert conn |> get("/people/register") |> response(404)
    end

    test "the login page links to no sign-up", %{conn: conn} do
      lv = open_page(conn, ~p"/people/log-in")

      refute on_page?(lv, "a[href='/people/register']")
    end
  end

  describe "re-authentication (sudo mode)" do
    setup %{conn: conn} do
      person = person_fixture()
      %{person: person, conn: log_in_person(conn, person)}
    end

    test "shows login page with email filled in", %{conn: conn, person: person} do
      page = %{html: html} = open_page(conn, ~p"/people/reauthenticate")

      assert html =~ "Sign in again to change your account."
      refute html =~ "Register"
      assert html =~ "Sign in with email"

      assert on_page?(page, ~s(#login_form_magic_email[type="email"][value="#{person.email}"]))
    end
  end

  # #173: the page a sign-in to an application lands on, as `EhosWeb.SignInController` leaves it.
  describe "signing in to an application" do
    @return_to "/oauth/authorize/continue?" <>
                 URI.encode_query(%{"client_id" => "equipment/production", "state" => "s"})

    defp signing_in(conn, why, opts \\ []) do
      return_to = Keyword.get(opts, :return_to, @return_to)
      at = System.os_time(:second) - Keyword.get(opts, :ago, 0)

      conn
      |> put_session(:person_return_to, return_to)
      |> put_session(:sign_in, %{"client_id" => "equipment/production", "why" => why, "at" => at})
    end

    test "someone signed in too long ago gets the bare page, the reason and a way out",
         %{conn: conn} do
      person = person_fixture()
      bind_role(person, "ehos.administrator")

      conn = conn |> log_in_person(person) |> signing_in("again")
      lv = open_page(conn, ~p"/people/log-in")

      assert page_text(lv, "#sign-in-again") =~ "equipment in production"
      refute on_page?(lv, "#sidebar")
      refute on_page?(lv, "#navigation")
      refute on_page?(lv, "#reauthenticate")
      assert on_page?(lv, ~s(#login_form_magic_email[value="#{person.email}"][readonly]))

      assert on_page?(
               lv,
               ~s(#log-out[href="/people/log-out?continue=sign-in"][data-method="delete"])
             )
    end

    test "an application that asks for a sign-in again (prompt=login) is not called too old",
         %{conn: conn} do
      conn = conn |> log_in_person(person_fixture()) |> signing_in("required")
      lv = open_page(conn, ~p"/people/log-in")

      assert page_text(lv, "#sign-in-asked") =~ "equipment in production"
      refute on_page?(lv, "#sign-in-again")
    end

    @tag evidence: "D-89"
    test "the terminal's sign-in says which local port asks, and to close the page if unasked",
         %{conn: conn} do
      return_to =
        "/oauth/authorize/continue?" <>
          URI.encode_query(%{
            "client_id" => "ehosctl",
            "redirect_uri" => "http://127.0.0.1:53682/callback"
          })

      at = System.os_time(:second)

      conn =
        conn
        |> log_in_person(person_fixture())
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, %{"client_id" => "ehosctl", "why" => "required", "at" => at})

      lv = open_page(conn, ~p"/people/log-in")

      notice = page_text(lv, "#terminal-sign-in")
      assert notice =~ "port 53682"
      assert notice =~ "ehosctl login"
    end

    test "an application's sign-in shows no terminal notice", %{conn: conn} do
      conn = conn |> log_in_person(person_fixture()) |> signing_in("required")
      lv = open_page(conn, ~p"/people/log-in")

      refute on_page?(lv, "#terminal-sign-in")
    end

    # #410: the terminal's notice, and its way to cancel, are for the terminal's sign-in only.
    test "someone signed in whom an application sends to log in is not told about the terminal",
         %{conn: conn} do
      conn = conn |> log_in_person(person_fixture()) |> signing_in("required")
      lv = open_page(conn, ~p"/people/log-in")

      assert on_page?(lv, "#sign-in-asked")
      refute on_page?(lv, "#terminal-needs-password")
      refute on_page?(lv, "#cancel-terminal-sign-in")
    end

    # #410: the notice is for someone already signed in whom the terminal sent back here.
    test "a log-in with no terminal waiting, or nobody signed in yet, is not told of a link",
         %{conn: conn} do
      signed_in = log_in_person(conn, person_fixture())
      lv = open_page(signed_in, ~p"/people/log-in")
      refute on_page?(lv, "#terminal-needs-password")

      return_to =
        "/oauth/authorize/continue?" <>
          URI.encode_query(%{
            "client_id" => "ehosctl",
            "redirect_uri" => "http://127.0.0.1:53682/callback"
          })

      terminal =
        conn
        |> init_test_session(%{})
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, %{
          "client_id" => "ehosctl",
          "why" => "required",
          "at" => System.os_time(:second)
        })

      lv = open_page(terminal, ~p"/people/log-in")
      assert on_page?(lv, "#terminal-sign-in")
      refute on_page?(lv, "#terminal-needs-password")
      refute on_page?(lv, "#cancel-terminal-sign-in")
    end

    test "someone not signed in is told which application they sign in to", %{conn: conn} do
      conn = conn |> init_test_session(%{}) |> signing_in("required")
      lv = open_page(conn, ~p"/people/log-in")

      assert page_text(lv, "#sign-in-to-application") =~ "equipment in production"
      refute on_page?(lv, "#sign-in-again")
      refute on_page?(lv, "#log-out")
    end

    # #178: a sign-in left for longer than 30 minutes is no longer in progress.
    test "a sign-in to an application left for longer than 30 minutes is not named",
         %{conn: conn} do
      conn = conn |> log_in_person(person_fixture()) |> signing_in("again", ago: 31 * 60)
      lv = open_page(conn, ~p"/people/log-in")

      assert on_page?(lv, "#signed-in-as")
      refute on_page?(lv, "#sign-in-again")
    end

    test "a return path whose client is not the one the sign-in names is not named",
         %{conn: conn} do
      return_to = "/oauth/authorize/continue?" <> URI.encode_query(%{"client_id" => "other/x"})
      conn = conn |> log_in_person(person_fixture()) |> signing_in("again", return_to: return_to)
      lv = open_page(conn, ~p"/people/log-in")

      assert on_page?(lv, "#signed-in-as")
    end

    test "re-authenticating for the console keeps its navigation and its reason", %{conn: conn} do
      conn =
        conn
        |> log_in_person(person_fixture())
        |> put_session(:person_return_to, ~p"/account/profile")

      lv = open_page(conn, ~p"/people/reauthenticate")

      assert on_page?(lv, "#reauthenticate")
      assert on_page?(lv, "#sidebar")
      refute on_page?(lv, "#sign-in-again")
    end
  end

  # #832: the log-in page is only a log-in page, whoever the browser is signed in as.
  describe "someone signed in on the log-in page" do
    setup %{conn: conn} do
      person = person_fixture()
      bind_role(person, "ehos.administrator")
      %{person: person, conn: log_in_person(conn, person)}
    end

    test "gets the bare page, an empty address and a way to log out", %{
      conn: conn,
      person: person
    } do
      lv = open_page(conn, ~p"/people/log-in")

      refute on_page?(lv, "#sidebar")
      refute on_page?(lv, "#navigation")
      refute on_page?(lv, "#reauthenticate")
      assert page_text(lv, "#signed-in-as") =~ person.email
      assert on_page?(lv, "#login_form_magic_email:not([readonly]):not([value])")
      assert on_page?(lv, ~s(#log-out[href="/people/log-out"][data-method="delete"]))
      refute on_page?(lv, "#log-in")
    end

    test "after a refused link is told so, and not asked to re-authenticate", %{conn: conn} do
      lv = open_page(conn, ~p"/people/log-in?link=refused")

      assert page_text(lv, "#link-refused") =~ "15 minutes"
      refute on_page?(lv, "#reauthenticate")
      refute on_page?(lv, "#sidebar")
      assert on_page?(lv, "#login_form_magic_email:not([readonly]):not([value])")
    end

    test "a refused link during an application's sign-in leaves the address empty", %{
      conn: conn
    } do
      at = System.os_time(:second)

      conn =
        conn
        |> put_session(:person_return_to, "/oauth/authorize/continue?client_id=equipment%2Fx")
        |> put_session(:sign_in, %{"client_id" => "equipment/x", "why" => "again", "at" => at})

      lv = open_page(conn, ~p"/people/log-in?link=refused")

      assert on_page?(lv, "#link-refused")
      assert on_page?(lv, "#login_form_magic_email:not([readonly]):not([value])")
    end
  end

  describe "the re-authentication page" do
    test "sends whoever is not signed in to log in", %{conn: conn} do
      assert conn |> get(~p"/people/reauthenticate") |> redirected_to() == ~p"/people/log-in"
    end

    test "asks again for a password it refused", %{conn: conn} do
      person = person_fixture()
      conn = log_in_person(conn, person)
      lv = open_page(conn, ~p"/people/reauthenticate")

      conn = submit(lv, "#login_form_password", %{"person[password]" => "not the password"})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "EHOS did not sign you in. The email address or the password is not correct."

      assert redirected_to(conn) == ~p"/people/reauthenticate"
    end

    test "sends a refused password to log in once the session has ended", %{conn: conn} do
      conn =
        post(conn, ~p"/people/log-in", %{
          "from" => "reauthenticate",
          "person" => %{"email" => "a@example.com", "password" => "not the password"}
        })

      assert redirected_to(conn) == ~p"/people/log-in"
    end

    test "stays after sending a link", %{conn: conn} do
      conn = log_in_person(conn, person_fixture())
      lv = open_page(conn, ~p"/people/reauthenticate")

      asked = submit(lv, "#login_form_magic")
      assert redirected_to(asked) == ~p"/people/reauthenticate"

      lv = asked |> recycle() |> open_page(~p"/people/reauthenticate")
      assert on_page?(lv, "#reauthenticate")
    end

    test "is the sign-in's bare page while one to an application is in progress", %{conn: conn} do
      at = System.os_time(:second)

      conn =
        conn
        |> log_in_person(person_fixture())
        |> put_session(:person_return_to, "/oauth/authorize/continue?client_id=equipment%2Fx")
        |> put_session(:sign_in, %{"client_id" => "equipment/x", "why" => "again", "at" => at})

      lv = open_page(conn, ~p"/people/reauthenticate")

      assert on_page?(lv, "#sign-in-again")
      refute on_page?(lv, "#reauthenticate")
      refute on_page?(lv, "#sidebar")
    end
  end
end

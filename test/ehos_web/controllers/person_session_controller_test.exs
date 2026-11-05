defmodule EhosWeb.PersonSessionControllerTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  alias Ehos.Accounts

  setup do
    %{unconfirmed_person: unconfirmed_person_fixture(), person: person_fixture()}
  end

  describe "POST /people/log-in - email and password" do
    test "logs the person in", %{conn: conn, person: person} do
      person = set_password(person)

      conn =
        post(conn, ~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => valid_person_password()}
        })

      assert get_session(conn, :person_token)
      assert redirected_to(conn) == ~p"/"

      # Now do a logged in request and assert on the menu
      conn = get(conn, ~p"/")
      response = html_response(conn, 200)
      assert response =~ person.email
      assert response =~ ~p"/people/settings"
      assert response =~ ~p"/people/log-out"
    end

    test "logs the person in with remember me", %{conn: conn, person: person} do
      person = set_password(person)

      conn =
        post(conn, ~p"/people/log-in", %{
          "person" => %{
            "email" => person.email,
            "password" => valid_person_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_ehos_web_person_remember_me"]
      assert redirected_to(conn) == ~p"/"
    end

    test "logs the person in with return to", %{conn: conn, person: person} do
      person = set_password(person)

      conn =
        conn
        |> init_test_session(person_return_to: "/foo/bar")
        |> post(~p"/people/log-in", %{
          "person" => %{
            "email" => person.email,
            "password" => valid_person_password()
          }
        })

      assert redirected_to(conn) == "/foo/bar"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "You are signed in."
    end

    test "redirects to login page with invalid credentials", %{conn: conn, person: person} do
      conn =
        post(conn, ~p"/people/log-in?mode=password", %{
          "person" => %{"email" => person.email, "password" => "invalid_password"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "EHOS did not sign you in. The email address or the password is not correct."

      assert redirected_to(conn) == ~p"/people/log-in"
    end
  end

  describe "POST /people/log-in - magic link" do
    test "logs the person in", %{conn: conn, person: person} do
      {token, _hashed_token} = generate_person_magic_link_token(person)

      conn =
        post(conn, ~p"/people/log-in", %{
          "person" => %{"token" => token}
        })

      assert get_session(conn, :person_token)
      assert redirected_to(conn) == ~p"/"

      # Now do a logged in request and assert on the menu
      conn = get(conn, ~p"/")
      response = html_response(conn, 200)
      assert response =~ person.email
      assert response =~ ~p"/people/settings"
      assert response =~ ~p"/people/log-out"
    end

    test "confirms unconfirmed person", %{conn: conn, unconfirmed_person: person} do
      {token, _hashed_token} = generate_person_magic_link_token(person)
      refute person.confirmed_at

      conn =
        post(conn, ~p"/people/log-in", %{
          "person" => %{"token" => token},
          "_action" => "confirmed"
        })

      assert get_session(conn, :person_token)
      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "You confirmed your account and signed in."

      assert Accounts.get_person!(person.id).confirmed_at

      # Now do a logged in request and assert on the menu
      conn = get(conn, ~p"/")
      response = html_response(conn, 200)
      assert response =~ person.email
      assert response =~ ~p"/people/settings"
      assert response =~ ~p"/people/log-out"
    end

    test "redirects to login page when magic link is invalid", %{conn: conn} do
      conn =
        post(conn, ~p"/people/log-in", %{
          "person" => %{"token" => "invalid"}
        })

      assert redirected_to(conn) == ~p"/people/log-in?link=refused"
    end
  end

  describe "DELETE /people/log-out" do
    # #830: "Sign in as someone else" on a refused sign-in begins its request again for whoever
    # signs in next, on EHOS's own log-in page, as the authorization endpoint would keep it.
    test "begins a refused request again for whoever signs in next", %{conn: conn, person: person} do
      serve_ledger()
      request = "client_id=ledger%2Fproduction&prompt=login&max_age=0&state=s"

      out =
        conn
        |> log_in_person(person)
        |> delete(~p"/people/log-out?#{%{continue: "sign-in", request: request}}")

      assert redirected_to(out) == ~p"/people/log-in"
      refute get_session(out, :person_token)

      assert get_session(out, :person_return_to) ==
               "/oauth/authorize/continue?client_id=ledger%2Fproduction&state=s"

      assert %{"client_id" => "ledger/production", "why" => "required", "at" => _} =
               get_session(out, :sign_in)
    end

    test "begins a refused request again when the session ended meanwhile", %{conn: conn} do
      serve_ledger()
      request = "client_id=ledger%2Fproduction&state=s"

      out =
        conn
        |> init_test_session(%{})
        |> delete(~p"/people/log-out?#{%{continue: "sign-in", request: request}}")

      assert redirected_to(out) == ~p"/people/log-in"
      assert get_session(out, :person_return_to) == "/oauth/authorize/continue?" <> request
    end

    test "logs out as always for a request it would not keep", %{conn: conn, person: person} do
      serve_ledger()

      for request <- [
            "state=s",
            "client_id=someone%27s+words",
            "client_id=ledger%2Fproduction&state=a&state=b",
            "client_id=ledger%2Fproduction&state=" <> String.duplicate("s", 2_000),
            "client_id=ledger%2Fproduction&state=%0D%0Aa"
          ] do
        out =
          conn
          |> log_in_person(person)
          |> delete(~p"/people/log-out?#{%{continue: "sign-in", request: request}}")

        if String.contains?(request, "%0D") do
          # Kept, re-encoded: the line break never reaches a header.
          assert get_session(out, :person_return_to) =~ "state=%0D%0Aa"
        else
          assert redirected_to(out) == ~p"/"
          refute get_session(out, :person_return_to)
        end
      end
    end

    defp serve_ledger do
      client = %Ehos.SignIn.Client{
        client_id: "ledger/production",
        redirect_uri: "https://ledger.production.ehos.test/auth/ehos/callback",
        post_logout_redirect_uri: "https://ledger.production.ehos.test/",
        jwks: %{"keys" => []},
        own: "ledger/production",
        resources: %{}
      }

      mock_fetch(%{"ledger/production" => client})
    end

    test "logs the person out", %{conn: conn, person: person} do
      conn = conn |> log_in_person(person) |> delete(~p"/people/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :person_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "You are signed out."
    end

    # #179: "Not you? Log out" on an application's sign-in keeps that sign-in for whoever signs in.
    test "from an application's sign-in, keeps it and goes back to log in",
         %{conn: conn, person: person} do
      return_to = "/oauth/authorize/continue?client_id=a%2Fb&state=s"
      started = System.os_time(:second) - 20 * 60
      sign_in = %{"client_id" => "a/b", "why" => "again", "at" => started}

      conn =
        conn
        |> log_in_person(person)
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, sign_in)
        |> delete(~p"/people/log-out?continue=sign-in")

      assert redirected_to(conn) == ~p"/people/log-in"
      refute get_session(conn, :person_token)
      assert get_session(conn, :person_return_to) == return_to
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Sign in to continue"

      # Whoever signs in next has the whole while, not what was left of it.
      assert %{"client_id" => "a/b", "why" => "again", "at" => at} = get_session(conn, :sign_in)
      assert at > started
    end

    test "asked to keep a sign-in there is none of, logs out as always",
         %{conn: conn, person: person} do
      conn =
        conn
        |> log_in_person(person)
        |> put_session(:person_return_to, "/people/settings")
        |> delete(~p"/people/log-out?continue=sign-in")

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :person_return_to)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "You are signed out."
    end

    test "nobody logged in cannot keep a sign-in alive by logging out", %{conn: conn} do
      return_to = "/oauth/authorize/continue?client_id=a%2Fb&state=s"
      started = System.os_time(:second) - 20 * 60

      conn =
        conn
        |> init_test_session(%{})
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, %{"client_id" => "a/b", "why" => "again", "at" => started})
        |> delete(~p"/people/log-out?continue=sign-in")

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :sign_in)
    end

    test "a session whose token was revoked cannot keep a sign-in alive",
         %{conn: conn, person: person} do
      return_to = "/oauth/authorize/continue?client_id=a%2Fb&state=s"
      started = System.os_time(:second) - 20 * 60
      conn = log_in_person(conn, person)
      Ehos.Accounts.delete_person_session_token(get_session(conn, :person_token))

      conn =
        conn
        |> put_session(:person_return_to, return_to)
        |> put_session(:sign_in, %{"client_id" => "a/b", "why" => "again", "at" => started})
        |> delete(~p"/people/log-out?continue=sign-in")

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :sign_in)
    end

    test "succeeds even if the person is not logged in", %{conn: conn} do
      conn = delete(conn, ~p"/people/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :person_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "You are signed out."
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients),
    do: Hammox.stub(Ehos.SignIn.ClientsMock, :fetch, &Map.fetch(clients, &1))
end

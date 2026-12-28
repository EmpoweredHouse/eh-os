defmodule EhosWeb.MailedLinkControllerTest do
  use EhosWeb.ConnCase, async: true

  import EhosWeb.PlainPage
  import Ehos.AccountsFixtures

  alias Ehos.Accounts

  setup do
    %{unconfirmed_person: unconfirmed_person_fixture(), confirmed_person: person_fixture()}
  end

  describe "Confirm person" do
    test "renders confirmation page for unconfirmed person", %{
      conn: conn,
      unconfirmed_person: person
    } do
      {token, _hashed} = generate_person_magic_link_token(person)

      %{html: html} = open_page(conn, ~p"/people/log-in/#{token}")
      assert html =~ "Confirm and stay signed in"
    end

    test "renders login page for confirmed person", %{conn: conn, confirmed_person: person} do
      {token, _hashed} = generate_person_magic_link_token(person)

      %{html: html} = open_page(conn, ~p"/people/log-in/#{token}")
      refute html =~ "Confirm my account"
      assert html =~ "Sign in and stay signed in on this device"
    end

    test "renders login page for already logged in person", %{
      conn: conn,
      confirmed_person: person
    } do
      conn = log_in_person(conn, person)

      {token, _hashed} = generate_person_magic_link_token(person)

      %{html: html} = open_page(conn, ~p"/people/log-in/#{token}")
      refute html =~ "Confirm my account"
      assert html =~ "Sign in"
    end

    test "confirms the given token once", %{conn: conn, unconfirmed_person: person} do
      {token, _hashed} = generate_person_magic_link_token(person)

      lv = open_page(conn, ~p"/people/log-in/#{token}")

      conn = submit(lv, "#confirmation_form")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "You confirmed your account and signed in."

      assert Accounts.get_person!(person.id).confirmed_at
      # we are logged in now
      assert get_session(conn, :person_token)
      assert redirected_to(conn) == ~p"/"

      # log out, new conn
      conn = build_conn()

      refused = get(conn, ~p"/people/log-in/#{token}")
      assert redirected_to(refused) == ~p"/people/log-in?link=refused"
      page = refused |> recycle() |> open_page(~p"/people/log-in?link=refused")
      assert on_page?(page, "#link-refused")
    end

    test "logs confirmed person in without changing confirmed_at", %{
      conn: conn,
      confirmed_person: person
    } do
      {token, _hashed} = generate_person_magic_link_token(person)

      lv = open_page(conn, ~p"/people/log-in/#{token}")

      conn = submit(lv, "#login_form")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "You are signed in."

      assert Accounts.get_person!(person.id).confirmed_at == person.confirmed_at

      # log out, new conn
      conn = build_conn()

      refused = get(conn, ~p"/people/log-in/#{token}")
      assert redirected_to(refused) == ~p"/people/log-in?link=refused"
      page = refused |> recycle() |> open_page(~p"/people/log-in?link=refused")
      assert on_page?(page, "#link-refused")
    end

    test "raises error for invalid token", %{conn: conn} do
      refused = get(conn, ~p"/people/log-in/invalid-token")
      assert redirected_to(refused) == ~p"/people/log-in?link=refused"
      page = refused |> recycle() |> open_page(~p"/people/log-in?link=refused")
      assert on_page?(page, "#link-refused")
    end
  end

  # #832: a link opened in a browser signed in as someone else.
  describe "a link for someone else than whoever is signed in" do
    setup %{conn: conn, confirmed_person: other} do
      signed_in = person_fixture()
      conn = log_in_person(conn, signed_in)
      %{conn: conn, signed_in: signed_in, other: other}
    end

    test "is bare, says who will be signed out, and is not spent by opening it", %{
      conn: conn,
      signed_in: signed_in,
      other: other
    } do
      {token, _hashed} = generate_person_magic_link_token(other)

      lv = open_page(conn, ~p"/people/log-in/#{token}")

      refute on_page?(lv, "#sidebar")
      refute on_page?(lv, "#log-in")
      assert page_text(lv, "#signs-out") =~ signed_in.email
      assert on_page?(lv, ~s(#login_form button[name="person[remember_me]"]))
      assert Accounts.get_person_by_magic_link_token(token).id == other.id
    end

    test "logs the other person in and says whoever was signed in was signed out", %{
      conn: conn,
      signed_in: signed_in,
      other: other
    } do
      previous = get_session(conn, :person_token)
      {token, _hashed} = generate_person_magic_link_token(other)

      lv = open_page(conn, ~p"/people/log-in/#{token}")
      conn = submit(lv, "#login_form")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "You are signed in. EHOS signed out #{signed_in.email}. You are #{other.email} now."

      assert redirected_to(conn) == ~p"/"

      assert {person, _at} =
               Accounts.get_person_by_session_token(get_session(conn, :person_token))

      assert person.id == other.id
      refute Accounts.get_person_by_session_token(previous)
    end

    test "says nothing of a sign-out when the link is the signed-in person's own", %{
      conn: conn,
      signed_in: signed_in
    } do
      {token, _hashed} = generate_person_magic_link_token(signed_in)

      lv = open_page(conn, ~p"/people/log-in/#{token}")

      refute on_page?(lv, "#signs-out")
    end
  end

  # D-261: the page does not check a password while the person types it; the answer to the form does.
  describe "a refused password" do
    setup do
      person = unconfirmed_person_fixture()
      {token, row} = Accounts.PersonToken.build_invitation_token(person, nil)
      Ehos.Repo.insert!(row)
      %{token: token}
    end

    test "comes back with why beside each field, the choice kept, and no password", c do
      page = open_page(c.conn, ~p"/people/log-in/#{c.token}")

      answered =
        submit(page, "#invitation_form", %{
          "person[password]" => "tooshort",
          "person[password_confirmation]" => "unlike"
        })

      refused = page(answered, 422)
      assert on_page?(refused, "#person_password-errors")
      assert on_page?(refused, "#person_password_confirmation-errors")
      assert on_page?(refused, "#invitation_remember_me[checked]")
      refute answered.resp_body =~ "tooshort"
      refute inspect(get_session(answered)) =~ "tooshort"
      assert Accounts.get_invitation(c.token)
    end

    test "is corrected on the page that came back", c do
      page = open_page(c.conn, ~p"/people/log-in/#{c.token}")
      short = %{"person[password]" => "short", "person[password_confirmation]" => "short"}
      long = "a password long enough"

      signed_in =
        page
        |> submit("#invitation_form", short)
        |> page(422)
        |> submit("#invitation_form", %{
          "person[password]" => long,
          "person[password_confirmation]" => long
        })

      assert redirected_to(signed_in) == ~p"/"
      assert get_session(signed_in, :person_token)
    end

    # Another submission, or its age, may end the link between the refusal and the page.
    test "on a link that ended meanwhile says that alone, and records the invitation", c do
      Ehos.Repo.delete_all(Accounts.PersonToken)

      refused =
        c.conn
        |> init_test_session(%{})
        |> Phoenix.Controller.fetch_flash()
        |> Phoenix.Controller.put_flash(:error, "Enter a valid password two times.")
        |> EhosWeb.MailedLinkController.refused_password(c.token, %{}, "invitation")

      assert redirected_to(refused) == ~p"/people/log-in?link=refused"
      assert refused.assigns.flash == %{}

      assert %{reason: "invalid_link", details: %{"method" => "invitation"}} =
               Ehos.Repo.get_by!(Ehos.Audit.Event, action: "session.sign_in")
    end
  end
end

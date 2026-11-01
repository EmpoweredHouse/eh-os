defmodule EhosWeb.PersonLive.ConfirmationTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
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

      {:ok, _lv, html} = live(conn, ~p"/people/log-in/#{token}")
      assert html =~ "Confirm and stay signed in"
    end

    test "renders login page for confirmed person", %{conn: conn, confirmed_person: person} do
      {token, _hashed} = generate_person_magic_link_token(person)

      {:ok, _lv, html} = live(conn, ~p"/people/log-in/#{token}")
      refute html =~ "Confirm my account"
      assert html =~ "Sign in and stay signed in on this device"
    end

    test "renders login page for already logged in person", %{
      conn: conn,
      confirmed_person: person
    } do
      conn = log_in_person(conn, person)

      {token, _hashed} = generate_person_magic_link_token(person)

      {:ok, _lv, html} = live(conn, ~p"/people/log-in/#{token}")
      refute html =~ "Confirm my account"
      assert html =~ "Sign in"
    end

    test "confirms the given token once", %{conn: conn, unconfirmed_person: person} do
      {token, _hashed} = generate_person_magic_link_token(person)

      {:ok, lv, _html} = live(conn, ~p"/people/log-in/#{token}")

      form = form(lv, "#confirmation_form", %{"person" => %{"token" => token}})
      render_submit(form)

      conn = follow_trigger_action(form, conn)

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "You confirmed your account and signed in."

      assert Accounts.get_person!(person.id).confirmed_at
      # we are logged in now
      assert get_session(conn, :person_token)
      assert redirected_to(conn) == ~p"/"

      # log out, new conn
      conn = build_conn()

      {:ok, lv, _html} =
        live(conn, ~p"/people/log-in/#{token}")
        |> follow_redirect(conn, ~p"/people/log-in?link=refused")

      assert has_element?(lv, "#link-refused")
    end

    test "logs confirmed person in without changing confirmed_at", %{
      conn: conn,
      confirmed_person: person
    } do
      {token, _hashed} = generate_person_magic_link_token(person)

      {:ok, lv, _html} = live(conn, ~p"/people/log-in/#{token}")

      form = form(lv, "#login_form", %{"person" => %{"token" => token}})
      render_submit(form)

      conn = follow_trigger_action(form, conn)

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "You are signed in."

      assert Accounts.get_person!(person.id).confirmed_at == person.confirmed_at

      # log out, new conn
      conn = build_conn()

      {:ok, lv, _html} =
        live(conn, ~p"/people/log-in/#{token}")
        |> follow_redirect(conn, ~p"/people/log-in?link=refused")

      assert has_element?(lv, "#link-refused")
    end

    test "raises error for invalid token", %{conn: conn} do
      {:ok, lv, _html} =
        live(conn, ~p"/people/log-in/invalid-token")
        |> follow_redirect(conn, ~p"/people/log-in?link=refused")

      assert has_element?(lv, "#link-refused")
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

      {:ok, lv, _html} = live(conn, ~p"/people/log-in/#{token}")

      refute has_element?(lv, "#sidebar")
      refute has_element?(lv, "#log-in")
      assert lv |> element("#signs-out") |> render() =~ signed_in.email
      assert has_element?(lv, ~s(#login_form button[name="person[remember_me]"]))
      assert Accounts.get_person_by_magic_link_token(token).id == other.id
    end

    test "logs the other person in and says whoever was signed in was signed out", %{
      conn: conn,
      signed_in: signed_in,
      other: other
    } do
      previous = get_session(conn, :person_token)
      {token, _hashed} = generate_person_magic_link_token(other)

      {:ok, lv, _html} = live(conn, ~p"/people/log-in/#{token}")
      form = form(lv, "#login_form", %{"person" => %{"token" => token}})
      render_submit(form)
      conn = follow_trigger_action(form, conn)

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

      {:ok, lv, _html} = live(conn, ~p"/people/log-in/#{token}")

      refute has_element?(lv, "#signs-out")
    end
  end
end

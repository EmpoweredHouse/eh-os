defmodule EhosWeb.PersonLive.WithoutMailTest do
  # Turns mail off for the whole node, which every other test reads.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Ehos.AccountsFixtures

  @moduletag evidence: "D-36"

  setup do
    mail = Application.fetch_env!(:ehos, :mail)
    Application.put_env(:ehos, :mail, Keyword.put(mail, :enabled, false))
    on_exit(fn -> Application.put_env(:ehos, :mail, mail) end)
  end

  # Fixtures mail as they create people; only what the page sends afterwards is under test.
  defp forget_sent_email do
    receive do
      {:email, _email} -> forget_sent_email()
    after
      0 -> :ok
    end
  end

  test "the login page says it cannot mail, and mails nothing", %{conn: conn} do
    person = person_fixture()
    forget_sent_email()
    {:ok, lv, html} = live(conn, ~p"/people/log-in")

    refute html =~ "local mail adapter"

    html =
      lv
      |> form("#login_form_magic", person: %{email: person.email})
      |> render_submit()

    assert html =~ "does not send email"
    refute html =~ "you will receive instructions"
    assert_no_email_sent()
  end

  test "an unknown address gets the same answer, so nothing is disclosed", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/people/log-in")

    html =
      lv
      |> form("#login_form_magic", person: %{email: "nobody@example.com"})
      |> render_submit()

    assert html =~ "does not send email"
  end

  describe "settings" do
    setup :register_and_log_in_person

    test "an email change is refused, since it would need a mailed confirmation", %{conn: conn} do
      forget_sent_email()
      {:ok, lv, _html} = live(conn, ~p"/people/settings")

      assert has_element?(lv, "#email_change_needs_mail")
      assert has_element?(lv, "#email_form button[disabled]")

      html =
        lv
        |> form("#email_form", person: %{email: unique_person_email()})
        |> render_submit()

      assert html =~ "does not send email"
      assert_no_email_sent()
    end
  end

  # #832: a refused link promises no new one where none can be mailed.
  test "a refused link points to an administrator", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/people/log-in?link=refused")

    assert lv |> element("#link-refused") |> render() =~
             "Ask the installation administrator for a new one."
  end
end

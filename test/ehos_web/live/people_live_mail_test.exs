defmodule EhosWeb.PeopleLiveMailTest do
  # Changes the mail settings for the whole node, which every other test reads.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonToken, Scope}
  alias Ehos.RoleBindings

  @moduletag evidence: "D-36"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people?new")
    forget_sent_email()
    %{view: view}
  end

  describe "without mail" do
    setup do
      mail = Application.fetch_env!(:ehos, :mail)
      Application.put_env(:ehos, :mail, Keyword.put(mail, :enabled, false))
      on_exit(fn -> Application.put_env(:ehos, :mail, mail) end)
    end

    test "an invitation shows the sign-in link once, and it signs the person in", %{
      conn: conn,
      view: view
    } do
      email = unique_person_email()

      view |> form("#invite-form", invitation: %{email: email}) |> render_submit()

      assert has_element?(view, "#invitation-link", email)
      [link] = Regex.run(~r{http[^<\s]+}, view |> element("#invitation-link code") |> render())
      assert_no_email_sent()

      {:ok, _lv, html} = live(conn, URI.parse(link).path)
      assert html =~ "Confirm and stay signed in"

      # The next invitation replaces it; it is not kept on the page.
      view |> form("#invite-form", invitation: %{email: unique_person_email()}) |> render_submit()
      refute has_element?(view, "#invitation-link", email)
    end

    test "the link is not shown once the form is left", %{view: view} do
      email = unique_person_email()
      view |> form("#invite-form", invitation: %{email: email}) |> render_submit()
      assert has_element?(view, "#invitation-link", email)

      view |> element("#back-to-people") |> render_click()

      refute has_element?(view, "#invitation-link")
    end

    @tag evidence: "D-47"
    test "an administrator invites again someone who holds roles, and is shown the link", %{
      view: view
    } do
      invitee = unconfirmed_person_fixture()
      bind_role(invitee, "ehos.platform_operator")

      view |> form("#invite-form", invitation: %{email: invitee.email}) |> render_submit()

      assert has_element?(view, "#invitation-link", invitee.email)
    end

    @tag evidence: "D-47"
    test "binding a role to someone who has not joined ends the link they were given", %{
      conn: conn
    } do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      invitee = unconfirmed_person_fixture()
      {:ok, _person, _token} = Accounts.invite_person(invitee.email)

      {:ok, _} =
        RoleBindings.bind(
          Scope.for_person(administrator),
          invitee.id,
          "ehos.platform_operator",
          :platform
        )

      refute Ehos.Repo.exists?(
               from t in PersonToken,
                 where: t.person_id == ^invitee.id and t.context == "login"
             )

      # The console says so to whoever binds, when there was a link to end.
      other = unconfirmed_person_fixture()
      {:ok, _person, _token} = Accounts.invite_person(other.email)
      {:ok, bindings, _html} = conn |> log_in_person(administrator) |> live(~p"/bindings?new")

      # Where first, then the roles there (#703).
      bindings
      |> form("#bind-form", binding: %{principal_id: other.id, scope: "platform"})
      |> render_change()

      html =
        bindings
        |> form("#bind-form",
          binding: %{principal_id: other.id, scope: "platform", roles: ["ehos.platform_operator"]}
        )
        |> render_submit()

      assert html =~ "earlier sign-in link no longer works"
    end

    test "a crafted invitation with no form shown is refused in the flash", %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people")

      render_submit(view, "invite", %{"invitation" => %{"email" => person_fixture().email}})

      assert has_element?(view, "#flash-error", "has joined already")

      render_submit(view, "invite", %{"invitation" => %{"email" => "no-at-sign"}})
      assert has_element?(view, "#flash-error", "EHOS did not invite them: the address")
    end

    test "no link is shown for someone who has already joined", %{view: view} do
      joined = person_fixture()

      view |> form("#invite-form", invitation: %{email: joined.email}) |> render_submit()

      assert has_element?(view, "#invitation_email-errors", "has joined already")
      assert has_element?(view, "#invitation_email[value='#{joined.email}']")
      refute has_element?(view, "#flash-error")
      refute has_element?(view, "#invitation-link")
    end
  end

  @tag evidence: "D-47"
  test "with mail too, binding a role to someone who has not joined ends their link" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    invitee = unconfirmed_person_fixture()
    {:ok, _person, _token} = Accounts.invite_person(invitee.email)

    {:ok, _} =
      RoleBindings.bind(
        Scope.for_person(administrator),
        invitee.id,
        "ehos.platform_operator",
        :platform
      )

    # Whatever mail is now, it may not be what the link was given out under.
    refute Ehos.Repo.exists?(
             from t in PersonToken,
               where: t.person_id == ^invitee.id and t.context == "login"
           )
  end

  @tag evidence: "D-47"
  test "the bindings page says a link ended only to a binder who can invite, and only when one did",
       %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    invited = unconfirmed_person_fixture()
    {:ok, _person, _token} = Accounts.invite_person(invited.email)
    never_invited = unconfirmed_person_fixture()
    # The page offers the people who exist when it opens.
    {:ok, page, _html} = conn |> log_in_person(administrator) |> live(~p"/bindings")

    # The list opens the form in its place, and shows again once it binds.
    bind = fn view, person ->
      view |> element("#new-binding") |> render_click()

      view
      |> form("#bind-form", binding: %{principal_id: person.id, scope: "platform"})
      |> render_change()

      view
      |> form("#bind-form",
        binding: %{principal_id: person.id, scope: "platform", roles: ["ehos.platform_operator"]}
      )
      |> render_submit()
    end

    # With mail, and a link to end: they can ask for another.
    assert bind.(page, invited) =~ "They can ask for a new one"

    # No link to end: nothing to say.
    refute bind.(page, never_invited) =~ "sign-in link"
  end

  describe "when the relay refuses" do
    setup do
      mailer = Application.fetch_env!(:ehos, Ehos.Mailer)

      Application.put_env(
        :ehos,
        Ehos.Mailer,
        Keyword.put(mailer, :adapter, Ehos.RefusingMailAdapter)
      )

      on_exit(fn -> Application.put_env(:ehos, Ehos.Mailer, mailer) end)
    end

    test "the page says the mail was not sent, and the person can be invited again", %{
      view: view
    } do
      email = unique_person_email()

      {html, _log} =
        with_log(fn ->
          view |> form("#invite-form", invitation: %{email: email}) |> render_submit()
        end)

      assert html =~ "could not send the email"
      refute has_element?(view, "#invitation-link")
      assert Accounts.get_person_by_email(email)
    end
  end

  # Fixtures mail as they create people; only what the page sends afterwards counts.
  defp forget_sent_email do
    receive do
      {:email, _email} -> forget_sent_email()
    after
      0 -> :ok
    end
  end
end

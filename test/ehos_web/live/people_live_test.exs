defmodule EhosWeb.PeopleLiveTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.GitHubAccountsFixtures
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonToken, Scope}
  alias Ehos.SignIn.RefreshStore

  @moduletag evidence: "D-31"

  # People the page should list are created before it mounts.
  defp administer(conn) do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people")
    {view, administrator}
  end

  # One person's view, opened from their row.
  defp edit(view, person) do
    view |> element("#people-#{person.id}-open") |> render_click()
    view
  end

  # The code in its own element: a pattern over the whole page can match another text first.
  defp shown_code(view, notice) do
    view |> element("#{notice} code") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()
  end

  test "someone who holds ehos.people.manage sees everyone, invited or joined", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    invited = unconfirmed_person_fixture()

    {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people")

    assert has_element?(view, "#people-#{administrator.id}", "joined")
    assert has_element?(view, "#people-#{invited.id}", "invited")
  end

  test "someone who holds neither is sent away and told which capability they lack",
       %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             conn |> log_in_person(operator) |> live(~p"/people")

    assert flash["error"] =~ "ehos.people.read"
  end

  describe "for a reader" do
    @describetag evidence: "D-80"

    test "lists people by name and email, with no invitation and no actions", %{conn: conn} do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      named = person_fixture()
      {:ok, named} = Accounts.rename_person(Scope.for_person(named), named, "Ada")

      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      assert has_element?(view, "#people-#{named.id}", "Ada")
      assert has_element?(view, "#people-#{named.id}", named.email)
      refute has_element?(view, "#invite-form")
      refute has_element?(view, "#people-#{named.id}-open")

      # The invitation's address, and a person's, take a reader to the list's (#688).
      assert {:error, {:live_redirect, %{to: "/people"}}} =
               conn |> log_in_person(reader) |> live(~p"/people?new")

      assert {:error, {:live_redirect, %{to: "/people"}}} =
               conn |> log_in_person(reader) |> live(~p"/people?edit=#{named.id}")
    end

    test "is refused when the events are sent anyway", %{conn: conn} do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      person = person_fixture()

      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      render_hook(view, "rename", %{"id" => person.id, "person" => %{"name" => "Mallory"}})
      render_hook(view, "disable", %{"id" => person.id})

      person = Accounts.get_person!(person.id)
      assert person.name == nil
      refute Person.disabled?(person)
    end

    test "an event without an id, or with one that is not text, changes nothing", %{conn: conn} do
      {view, _administrator} = administer(conn)

      for event <- ["rename", "disable", "enable", "sign_out_terminals"] do
        render_hook(view, event, %{})
        render_hook(view, event, %{"id" => %{"a" => "b"}})
      end

      assert render(view) =~ "People"
    end
  end

  describe "renaming" do
    @describetag evidence: "D-80"

    test "a manager renames someone on their own view, and is back at the list", %{conn: conn} do
      person = person_fixture()
      {view, _administrator} = administer(conn)

      view = edit(view, person)
      refute has_element?(view, "#people")
      view |> form("#name-form-#{person.id}", person: %{name: "Grace Hopper"}) |> render_submit()

      assert_patch(view, ~p"/people")
      assert has_element?(view, "#people-#{person.id}", "Grace Hopper")
      assert Accounts.get_person!(person.id).name == "Grace Hopper"
    end

    test "the list shows each person by name and email, then their state", %{conn: conn} do
      {view, _administrator} = administer(conn)

      # `#people-table` is the table's body.
      assert has_element?(view, "table:has(#people-table) th:nth-child(1)", "Person")
      assert has_element?(view, "table:has(#people-table) th:nth-child(2)", "State")
    end

    # The page's mount reads whether the viewer manages people once; a view of one person asks
    # again, so one whose role was taken while the list stayed open is not shown a person.
    test "a manager whose role is taken while the list is open opens no one", %{conn: conn} do
      administrator = person_fixture()
      binding = bind_role(administrator, "ehos.administrator")
      bind_role(administrator, "ehos.people_reader")
      person = person_fixture()
      {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people")

      Ehos.Repo.delete!(binding)
      render_patch(view, ~p"/people?edit=#{person.id}")

      assert_patch(view, ~p"/people")
      refute has_element?(view, "#name-form-#{person.id}")
    end

    test "an id that names no one opens no one", %{conn: conn} do
      {_view, administrator} = administer(conn)

      assert {:error, {:live_redirect, %{to: "/people"}}} =
               conn |> log_in_person(administrator) |> live(~p"/people?edit=not-a-uuid")
    end

    test "a person who no longer exists is not opened", %{conn: conn} do
      {_view, administrator} = administer(conn)
      conn = log_in_person(conn, administrator)

      assert {:error, {:live_redirect, %{to: "/people", flash: %{"error" => error}}}} =
               live(conn, ~p"/people?edit=#{Ecto.UUID.generate()}")

      assert error =~ "no longer exists"
    end

    test "a manager names the person at invitation", %{conn: conn} do
      {view, _administrator} = administer(conn)
      view |> element("#invite-person") |> render_click()
      email = unique_person_email()

      view
      |> form("#invite-form", invitation: %{email: email, name: "Ada Lovelace"})
      |> render_submit()

      assert Accounts.get_person_by_email(email).name == "Ada Lovelace"
    end
  end

  test "someone signed out is asked to sign in first", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/people")
  end

  describe "inviting" do
    test "mails the invited person a sign-in link and lists them as invited", %{conn: conn} do
      {view, _administrator} = administer(conn)
      email = unique_person_email()
      forget_sent_email()

      # D-223: the head of the card opens the invitation under it, and the list stays.
      view |> element("#invite-person") |> render_click()
      assert has_element?(view, "#people #invite-form")

      view |> form("#invite-form", invitation: %{email: email}) |> render_submit()

      assert_patch(view, ~p"/people")
      invited = Accounts.get_person_by_email(email)
      assert has_element?(view, "#people-#{invited.id}", "invited")

      # With no name yet, the row still has its two lines: a stand-in for the name, then the email.
      assert has_element?(view, "#people-#{invited.id}", "No name yet")
      assert has_element?(view, "#people-#{invited.id}-email", email)
      refute has_element?(view, "#invitation-link")
      assert_email_sent(to: [{"", email}])
    end

    test "the invitation is left with Cancel, and the list is still there", %{conn: conn} do
      {_view, administrator} = administer(conn)
      {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people?new")
      assert has_element?(view, "#invite-form")
      assert has_element?(view, "#people-#{administrator.id}")

      view |> element("#cancel-invite") |> render_click()

      assert_patch(view, ~p"/people")
      refute has_element?(view, "#invite-form")
      assert has_element?(view, "#people-#{administrator.id}")
    end

    # D-39: an event for the list, sent while the form stands in its place, is answered.
    test "an event for the list is answered while the form is open", %{conn: conn} do
      {_view, administrator} = administer(conn)
      other = person_fixture()
      {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people?new")

      render_click(view, "disable", %{"id" => other.id})

      assert has_element?(view, "#flash-info", "You disabled #{other.email}.")
      assert has_element?(view, "#invite-form")
    end

    test "shows why an address is refused", %{conn: conn} do
      {view, _administrator} = administer(conn)
      view |> element("#invite-person") |> render_click()

      html = view |> form("#invite-form", invitation: %{email: "no-at-sign"}) |> render_submit()

      assert html =~ "must have the @ sign and no spaces"
      assert Accounts.get_person_by_email("no-at-sign") == nil
    end

    # D-39: a crafted event can send anything as the address, or none.
    @tag evidence: "D-39"
    test "refuses, and records, an address that is not a string", %{conn: conn} do
      {view, administrator} = administer(conn)

      for params <- [%{"invitation" => %{"email" => %{"x" => "1"}}}, %{"invitation" => "x"}, %{}] do
        render_submit(view, "invite", params)
      end

      rows =
        Ehos.Repo.all_by(Ehos.Audit.Event, action: "person.invite", actor_id: administrator.id)

      assert length(rows) == 3
      assert Enum.all?(rows, &({&1.outcome, &1.reason} == {:refused, "invalid"}))
    end
  end

  describe "signing out a person's terminals" do
    @describetag evidence: "D-89"

    test "a manager signs every terminal of a person out, without disabling them",
         %{conn: conn} do
      person = person_fixture()
      issued = terminal_sign_in_fixture(person)
      {view, _administrator} = administer(conn)

      view = edit(view, person)
      view |> element("#sign-out-terminals-#{person.id}") |> render_click()

      assert render(view) =~ "You signed out all terminals of #{person.email}."
      assert RefreshStore.get(Secret.hash(issued.token)) == :error
      refute Person.disabled?(Accounts.get_person!(person.id))
    end

    test "a reader's crafted event signs nobody out", %{conn: conn} do
      person = person_fixture()
      issued = terminal_sign_in_fixture(person)
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      refute has_element?(view, "#sign-out-terminals-#{person.id}")
      view |> render_hook("sign_out_terminals", %{"id" => person.id})

      assert {:ok, _} = RefreshStore.get(Secret.hash(issued.token))
    end
  end

  describe "a code in place of a person's mailbox" do
    @describetag evidence: "D-257"

    test "is shown once to the people manager, and stands in for the person's old mailbox", c do
      person = person_fixture()
      scope = Scope.for_person(person)

      {:ok, _person} =
        Accounts.request_email_change(
          scope,
          %{"email" => unique_person_email()},
          &"https://x/#{&1}"
        )

      {view, _administrator} = administer(c.conn)
      view = edit(view, person)

      view |> element("#give-mailbox-code-#{person.id}") |> render_click()
      code = shown_code(view, "#mailbox-code")

      assert {:ok, {:waiting, %{old_confirmed?: true}}} =
               Accounts.confirm_email_change_with_code(
                 scope,
                 Accounts.email_change(scope).id,
                 code
               )

      # A patch away from the page forgets it.
      view |> render_patch(~p"/people?edit=#{person.id}")
      refute has_element?(view, "#mailbox-code")
    end

    test "is no longer shown once the person is disabled, which ends it", c do
      person = person_fixture()

      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(person),
          %{"email" => unique_person_email()},
          &"https://x/#{&1}"
        )

      {view, _administrator} = administer(c.conn)
      view = edit(view, person)
      view |> element("#give-mailbox-code-#{person.id}") |> render_click()
      assert has_element?(view, "#mailbox-code")

      view |> element("#disable-#{person.id}") |> render_click()

      refute has_element?(view, "#mailbox-code")
    end

    test "is not offered without mail, nor to a person who has not joined", c do
      invited = unconfirmed_person_fixture()
      {view, _administrator} = administer(c.conn)
      refute view |> edit(invited) |> has_element?("#give-mailbox-code-#{invited.id}")

      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      person = person_fixture()
      {view, _administrator} = administer(c.conn)
      refute view |> edit(person) |> has_element?("#give-mailbox-code-#{person.id}")
    end
  end

  describe "a person's second factors, after a lost phone" do
    @describetag evidence: "D-257"

    test "the list says who has a second factor, never which", c do
      person = person_fixture()
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(person)
      without = person_fixture()

      {view, _administrator} = administer(c.conn)

      assert has_element?(view, "#people-#{person.id}-second-factor", "Yes")
      assert has_element?(view, "#people-#{without.id}-second-factor", "No")
    end

    test "a people manager removes them, and EHOS ends the person's sessions", c do
      person = person_fixture()
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(person)
      session = build_conn() |> log_in_person(person) |> get_session(:person_token)

      {view, _administrator} = administer(c.conn)
      view = edit(view, person)

      assert render_click(element(view, "#remove-second-factors-#{person.id}")) =~
               "You removed the second factors of #{person.email}"

      refute Accounts.second_factor?(person)
      refute Accounts.get_person_by_session_token(session)
      refute has_element?(view, "#remove-second-factors-#{person.id}")
    end

    test "a people manager lets the person enter codes again, and the factors stay", c do
      person = person_fixture()
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(person)

      {view, _administrator} = administer(c.conn)
      view = edit(view, person)

      assert render_click(element(view, "#count-again-#{person.id}")) =~
               "#{person.email} can enter codes again"

      assert Accounts.second_factor?(person)
    end

    test "without mail, a people manager gives a code for a person with no factor, shown once",
         c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      person = person_fixture()

      {view, _administrator} = administer(c.conn)
      view = edit(view, person)

      view |> element("#give-second-factor-code-#{person.id}") |> render_click()
      assert shown_code(view, "#second-factor-code") =~ ~r/\A[A-Z2-9]{5}-[A-Z2-9]{5}\z/
      refute has_element?(view, "#mailbox-code")

      view |> render_patch(~p"/people?edit=#{person.id}")
      refute has_element?(view, "#second-factor-code")
    end

    test "with mail, no code is offered, and the section is not on one's own page", c do
      person = person_fixture()
      {view, administrator} = administer(c.conn)

      refute view |> edit(person) |> has_element?("#give-second-factor-code-#{person.id}")
      view |> render_patch(~p"/people?edit=#{administrator.id}")
      refute has_element?(view, "#second-factor")
    end
  end

  describe "disabling" do
    test "ends the person's sessions and shows them as disabled", %{conn: conn} do
      {view, _administrator} = administer(conn)
      person = person_fixture()
      session = Ehos.AccountsFixtures.person_session_token(person)
      # The topic EhosWeb.PersonAuth puts in the session, on which open pages are disconnected:
      # the session's sign-in's (#2819).
      EhosWeb.Endpoint.subscribe(
        "people_sessions:sign_in:#{Accounts.session_sign_in_sid(session)}"
      )

      view |> render_hook("disable", %{"id" => person.id})

      assert has_element?(view, "#people-#{person.id}", "disabled")
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert Accounts.get_person_by_session_token(session) == nil
      assert Ehos.Repo.all_by(PersonToken, person_id: person.id) == []
    end

    test "a disabled person's session no longer opens the console", %{conn: conn} do
      person = person_fixture()
      {view, _administrator} = administer(conn)
      signed_in = log_in_person(build_conn(), person)

      view |> edit(person) |> element("#disable-#{person.id}") |> render_click()

      assert {:error, {:redirect, %{to: "/people/log-in"}}} =
               live(signed_in, ~p"/account/profile")
    end

    test "re-enabling lets them sign in again", %{conn: conn} do
      person = person_fixture()
      {view, _administrator} = administer(conn)
      view |> edit(person) |> element("#disable-#{person.id}") |> render_click()

      view |> element("#enable-#{person.id}") |> render_click()

      assert has_element?(view, "#sign-out-terminals-#{person.id}")
      refute Person.disabled?(Accounts.get_person!(person.id))
    end

    test "offers no sign-in on one's own view, and refuses disabling oneself", %{conn: conn} do
      {view, administrator} = administer(conn)

      view = edit(view, administrator)
      assert has_element?(view, "#name-form-#{administrator.id}")
      refute has_element?(view, "#sign-in")
      html = render_hook(view, "disable", %{"id" => administrator.id})

      assert html =~ "You cannot disable yourself."
      refute Person.disabled?(Accounts.get_person!(administrator.id))
    end

    test "says so when the person no longer exists", %{conn: conn} do
      {view, _administrator} = administer(conn)

      assert render_hook(view, "disable", %{"id" => "not-a-uuid"}) =~ "no longer exists"
      assert render_hook(view, "enable", %{"id" => Ecto.UUID.generate()}) =~ "no longer exists"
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

  describe "the layout (D-223)" do
    @describetag evidence: "D-223"

    test "People is a table card, with Invite in its head and a search past 8 people", %{
      conn: conn
    } do
      for _n <- 1..8, do: person_fixture()
      target = person_fixture()
      {view, _administrator} = administer(conn)

      assert has_element?(view, "#object-header h1", "People")
      assert has_element?(view, "#people #invite-person")
      assert has_element?(view, "#people-search")

      view |> element("#people-search") |> render_change(%{query: target.email})

      assert has_element?(view, "#people-#{target.id}")

      shown =
        view |> render() |> LazyHTML.from_document() |> LazyHTML.query("#people-table > tr")

      assert Enum.count(shown) == 1
    end

    test "the page of a person has People in its path, their state, and their roles' page", %{
      conn: conn
    } do
      person = person_fixture()
      {view, _administrator} = administer(conn)

      view = edit(view, person)

      assert has_element?(view, ~s(#object-path a[href="/people"]), "People")
      assert has_element?(view, "#object-header h1", person.email)
      assert has_element?(view, "#person-state", "joined")
      assert has_element?(view, ~s(#person-roles[href="/bindings/#{person.id}"]))
      assert has_element?(view, "#sign-in")
    end

    # #2368: the person's GitHub accounts, which the API gives a people manager.
    @tag evidence: "D-222"
    test "the page of a person lists the GitHub accounts they linked", %{conn: conn} do
      person = person_fixture()
      other = person_fixture()

      account =
        github_account_fixture(person, login: "grace-gh")

      {view, _administrator} = administer(conn)

      view = edit(view, person)

      assert has_element?(view, "#person-github-#{account.id}", "grace-gh")
      assert has_element?(view, "#person-github-#{account.id}", "signed in with GitHub")

      render_patch(view, ~p"/people?edit=#{other.id}")

      assert has_element?(view, "#person-github-empty", "No GitHub accounts")
    end

    test "a reader who manages role bindings opens a person's roles from the list", %{
      conn: conn
    } do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      bind_role(reader, "ehos.application_administrator")
      person = person_fixture()

      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      assert has_element?(view, ~s(#people-#{person.id}-open[href="/bindings/#{person.id}"]))
    end
  end

  # #2367: where each person holds a role, as far as the reader manages role bindings.
  describe "the column Roles in" do
    @describetag evidence: "D-223"

    test "a manager of role bindings sees where each person holds a role", %{conn: conn} do
      grace = person_fixture()
      bind_role(grace, "ehos.people_reader")
      nobody = person_fixture()
      {view, _administrator} = administer(conn)

      assert has_element?(view, "#people-#{grace.id}-roles", "the whole platform")

      shown =
        view |> element("#people-#{nobody.id}-roles") |> render() |> LazyHTML.from_fragment()

      assert shown |> LazyHTML.text() |> String.trim() == ""
    end

    test "an application administrator sees only the places they manage", %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      name = "roles#{System.unique_integer([:positive])}"
      version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      bind_role(reader, "ehos.application_administrator", {:application, version.application_id})
      grace = person_fixture()
      bind_role(grace, "ehos.log_reader", {:application, version.application_id})
      bind_role(grace, "ehos.platform_operator")

      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      assert has_element?(view, "#people-#{grace.id}-roles", name)
      refute has_element?(view, "#people-#{grace.id}-roles", "the whole platform")
    end

    test "a reader who manages no role bindings has no such column", %{conn: conn} do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      {:ok, view, _html} = conn |> log_in_person(reader) |> live(~p"/people")

      assert has_element?(view, "#people-#{reader.id}")
      refute has_element?(view, "#people-#{reader.id}-roles")
    end
  end
end

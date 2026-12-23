defmodule EhosWeb.AccountTest do
  # D-223: a person's account is one object, opened from the account box, with one row of tabs:
  # Roles, Profile, Sign-ins, AI assistants, Credentials, Data sessions and Activity. Each tab's
  # page draws the account's frame, marks its tab, and shows its sections by the ids that
  # docs/console-map.md names.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query, only: [where: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox
  import Phoenix.LiveViewTest

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.SignIn.SettingsMock

  @tabs ~w(roles profile sign-ins second-factor assistants credentials data-sessions activity)

  setup do
    stub(SettingsMock, :mcp_server?, fn -> true end)
    person = person_fixture()
    {:ok, person} = Accounts.rename_person(Scope.for_person(person), person, "Ola Nowak")
    %{person: person}
  end

  describe "the frame" do
    for {path, tab, sections} <- [
          {"/account/roles", "roles", ~w(my-bindings agents)},
          {"/account/profile", "profile", ~w(profile theme)},
          {"/account/sign-ins", "sign-ins", ~w(terminals assistant-sign-ins)},
          {"/account/second-factor", "second-factor", ~w(second-factors)},
          {"/account/assistants", "assistants",
           ~w(mcp-addresses assistant-steps assistant-consent)},
          {"/account/credentials", "credentials", ~w(credential-form)},
          {"/account/data-sessions", "data-sessions", ~w(my-data-sessions)},
          {"/account/activity", "activity", ~w(my-activity)},
          {"/account/profile/theme", "profile", ~w(theme)},
          {"/account/profile/github", "profile", ~w(link-github-account my-github-accounts)}
        ] do
      test "#{path} is the tab #{tab} of the account, with its sections", %{conn: conn} = c do
        {:ok, view, _html} = conn |> log_in_person(c.person) |> live(unquote(path))

        assert has_element?(view, "#object-header h1", ~r/^\s*Ola Nowak\s*$/)
        assert has_element?(view, "#account-about", c.person.email)
        assert tab_ids(view) == @tabs
        assert active_tab(view) == [unquote(tab)]

        for section <- unquote(sections),
            do: assert(has_element?(view, "##{section}"), "no ##{section}")
      end
    end

    test "the account box opens the account, and holds none of its pages",
         %{conn: conn} = c do
      {:ok, view, _html} = conn |> log_in_person(c.person) |> live(~p"/account/roles")

      assert has_element?(view, ~s(#account #account-open[href="/account/roles"]))
      refute has_element?(view, "#account a:not(#account-open):not(#log-out)")
    end

    @tag evidence: "D-131"
    test "someone who may not open the console gets Profile, Sign-ins and Second factor alone, bare",
         %{conn: conn} = c do
      {:ok, view, _html} =
        conn |> log_in_person(c.person, member: false) |> live(~p"/account/profile")

      refute has_element?(view, "#sidebar")
      assert tab_ids(view) == ~w(profile sign-ins second-factor)
      assert active_tab(view) == ["profile"]
      refute has_element?(view, "#github-accounts-row")
    end
  end

  describe "Profile and Sign-ins" do
    test "the tabs are pages of their own, each at its address", %{conn: conn} = c do
      conn = log_in_person(conn, c.person)
      {:ok, view, _html} = live(conn, ~p"/account/profile")

      assert has_element?(view, "#name_form")
      refute has_element?(view, "#terminals")

      {:ok, sign_ins, _html} =
        view |> element("#object-tab-sign-ins") |> render_click() |> follow_redirect(conn)

      assert active_tab(sign_ins) == ["sign-ins"]
      assert has_element?(sign_ins, "#terminals")
      refute has_element?(sign_ins, "#name_form")

      {:ok, profile, _html} =
        sign_ins |> element("#object-tab-profile") |> render_click() |> follow_redirect(conn)

      assert has_element?(profile, "#email_form")
    end

    test "Sign-ins opened from Profile by its tab lists the sign-ins", %{conn: conn} = c do
      terminal = terminal_sign_in_fixture(c.person)
      staging = environment_fixture(%{type: "ephemeral"})
      assistant = assistant_sign_in_fixture(c.person, staging)
      conn = log_in_person(conn, c.person)

      {:ok, view, _html} = live(conn, ~p"/account/profile")

      {:ok, view, _html} =
        view |> element("#object-tab-sign-ins") |> render_click() |> follow_redirect(conn)

      assert has_element?(view, "#terminals-#{terminal.family_id}")
      assert has_element?(view, "#assistant_sign_ins-#{assistant.family_id}")
    end

    test "Profile holds the name, the email, the password and the theme", %{conn: conn} = c do
      {:ok, view, _html} = conn |> log_in_person(c.person) |> live(~p"/account/profile")

      for form <- ~w(name_form email_form password_form),
          do: assert(has_element?(view, "#profile ##{form}"))

      for theme <- ~w(system light dark),
          do: assert(has_element?(view, "#theme #theme-toggle [data-phx-theme=#{theme}]"))
    end

    test "Profile's row GitHub leads to the GitHub accounts linked to the person",
         %{conn: conn} = c do
      conn = log_in_person(conn, c.person)
      {:ok, view, _html} = live(conn, ~p"/account/profile")

      {:ok, github, _html} =
        view
        |> element(
          ~s(#profile #github-accounts-row a#github-accounts-link[href="/account/profile/github"])
        )
        |> render_click()
        |> follow_redirect(conn)

      assert active_tab(github) == ["profile"]
      assert has_element?(github, "#link-github-account")
    end

    test "a new name shows in the account's header", %{conn: conn} = c do
      {:ok, view, _html} = conn |> log_in_person(c.person) |> live(~p"/account/profile")

      view |> form("#name_form", %{"person" => %{"name" => "Ola Kowalska"}}) |> render_submit()

      assert has_element?(view, "#object-header h1", ~r/^\s*Ola Kowalska\s*$/)
    end

    @tag evidence: "D-214"
    test "Sign-ins lists the terminals and the AI assistants, and ends a sign-in of each",
         %{conn: conn} = c do
      terminal = terminal_sign_in_fixture(c.person)
      staging = environment_fixture(%{type: "ephemeral"})
      assistant = assistant_sign_in_fixture(c.person, staging)

      {:ok, view, _html} =
        conn |> log_in_person(c.person) |> live(~p"/account/sign-ins")

      assert has_element?(view, "#terminals-#{terminal.family_id}")
      assert has_element?(view, "#assistant_sign_ins-#{assistant.family_id}", staging.name)

      view |> element("#sign-out-#{terminal.family_id}") |> render_click()
      view |> element("#end-assistant-sign-in-#{assistant.family_id}") |> render_click()

      assert has_element?(view, "#no-terminals")
      assert has_element?(view, "#no-assistant-sign-ins")
    end

    @tag evidence: "D-214"
    test "Sign-ins tells someone without the console how to end their assistants' sign-ins",
         %{conn: conn} = c do
      conn = log_in_person(conn, c.person)
      Ehos.Repo.delete_all(where(Ehos.Authority.RoleBinding, principal_id: ^c.person.id))
      {:ok, view, _html} = live(conn, ~p"/account/sign-ins")

      assert has_element?(view, "#terminals")
      assert has_element?(view, "#assistant-sign-ins-ended-by-password")
      refute has_element?(view, "#assistant-sign-ins")
    end
  end

  describe "AI assistants" do
    test "leads to Sign-ins for the AI assistants signed in", %{conn: conn} = c do
      {:ok, view, _html} = conn |> log_in_person(c.person) |> live(~p"/account/assistants")

      refute has_element?(view, "#assistant-sign-ins")

      assert has_element?(
               view,
               ~s(#assistant-sign-ins-moved a[href="/account/sign-ins"])
             )
    end
  end

  describe "Roles" do
    test "the form of a new agent opens under the head of its card, above the list",
         %{conn: conn} = c do
      {:ok, view, _html} = conn |> log_in_person(c.person) |> live(~p"/account/roles")

      view |> element("#new-agent") |> render_click()

      assert_patch(view, "/account/roles?new")
      assert has_element?(view, "#agents #agent-form")
      assert has_element?(view, "#my-bindings")
      assert has_element?(view, "#agents #no-agents")
    end
  end

  defp tab_ids(view), do: view |> query("#object-tabs a") |> Enum.map(&tab_id/1)

  defp active_tab(view),
    do: view |> query(~s(#object-tabs a[aria-current="page"])) |> Enum.map(&tab_id/1)

  defp tab_id("object-tab-" <> id), do: id

  defp query(view, selector) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute("id")
  end
end

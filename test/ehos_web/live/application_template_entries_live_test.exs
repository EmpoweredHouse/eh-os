defmodule EhosWeb.ApplicationTemplateEntriesLiveTest do
  # D-161 in the console: on an application's environment templates' tab, a person who manages its
  # role bindings sets and removes role entries, and a people manager gives and withdraws the
  # standing people agreement; the template's page lists the applications that hold them. Each test
  # names its application and template uniquely, so the module runs beside others.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Environments.Templates
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-161"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "tryout#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "previews-#{System.unique_integer([:positive])}"
      })

    binder = person_fixture()
    bind_role(binder, "ehos.application_administrator", {:application, version.application_id})

    %{
      conn: conn,
      administrator: administrator,
      binder: binder,
      tester: person_fixture(),
      application: name,
      application_id: version.application_id,
      template: template.name
    }
  end

  defp tab(c, person),
    do:
      live(
        log_in_person(c.conn, person),
        ~p"/applications/#{c.application}/previews"
      )

  defp add_entry(view, c, person \\ nil) do
    view
    |> form("#role-entry-form",
      role_entry: %{
        template: c.template,
        person: (person || c.tester).id,
        role: "#{c.application}.accountant"
      }
    )
    |> render_submit()
  end

  test "a person who manages its role bindings adds a role entry, sees who set it, and removes it",
       c do
    {:ok, view, _html} = tab(c, c.binder)

    assert has_element?(view, "#object-tab-previews", "Previews")
    # #2386: the form starts closed; its button opens it, and the reasons a preview skips a role
    # are under the cards.
    assert has_element?(view, "#give-role[aria-controls=role-entry-form]")
    assert has_element?(view, "#role-entry-form.hidden")
    assert has_element?(view, "#previews-limits-roles", "when the first version runs")
    # The panel says only what holds for the cards the person sees.
    refute has_element?(view, "#previews-limits-people")
    assert has_element?(view, "#no-role-entries-#{c.template}")
    # The roles offered are the application's, the people only people.
    assert has_element?(
             view,
             "#role-entry-form option[value='#{c.application}.accountant']"
           )

    assert has_element?(view, "#role-entry-form option[value='#{c.tester.id}']")
    # #2386: the form gives the role in the environment template the tab shows.
    assert has_element?(view, "#role-entry-form input[type=hidden][value='#{c.template}']")
    # A standing people agreement is a people manager's, not shown to them.
    refute has_element?(view, "#template-people-#{c.template}")

    add_entry(view, c)

    assert has_element?(
             view,
             "#flash-info",
             "You gave the role #{c.application}.accountant in the previews made from #{c.template}."
           )

    assert {:ok, [listed]} =
             TemplateEntries.role_entries(Scope.for_person(c.binder), c.application, c.template)

    row = "#role-entry-#{listed.entry.id}"
    assert has_element?(view, row, c.tester.email)
    assert has_element?(view, row, "#{c.application}.accountant")
    assert has_element?(view, row, "by #{c.binder.email}")

    assert has_element?(
             view,
             "#remove-role-entry-#{listed.entry.id}[data-confirm*='Role bindings that exist already stay.']"
           )

    view |> element("#remove-role-entry-#{listed.entry.id}") |> render_click()

    assert has_element?(view, "#flash-info", "You removed the role")
    assert has_element?(view, "#no-role-entries-#{c.template}")

    assert TemplateEntries.role_entries(Scope.for_person(c.binder), c.application, c.template) ==
             {:ok, []}
  end

  test "a role entry refused as set already keeps what the form held", c do
    {:ok, view, _html} = tab(c, c.binder)

    add_entry(view, c)
    add_entry(view, c)

    assert has_element?(view, "#flash-error", "already holds this role entry")
    assert has_element?(view, "#role-entry-form option[value='#{c.tester.id}'][selected]")

    assert has_element?(
             view,
             "#role-entry-form option[value='#{c.application}.accountant'][selected]"
           )
  end

  test "a people manager gives the standing people agreement and withdraws it", c do
    {:ok, view, _html} = tab(c, c.administrator)

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "may not read the list of people"
           )

    # Nothing bounds a template's: what a version asks bounds each preview's.
    view |> element("#give-template-people-#{c.template}-company") |> render_click()

    assert has_element?(
             view,
             "#flash-info",
             "also in a preview that exists already"
           )

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "by #{c.administrator.email}"
           )

    view |> element("#withdraw-template-people-#{c.template}") |> render_click()

    assert has_element?(view, "#flash-info", "You withdrew the people agreement")

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "may not read the list of people"
           )

    assert TemplateEntries.people_agreement(
             Scope.for_person(c.administrator),
             c.application,
             c.template
           ) == {:ok, nil}
  end

  @tag evidence: "D-259"
  test "a people manager changes each part of the standing people agreement", c do
    {:ok, view, _html} = tab(c, c.administrator)
    give = "#give-template-people-#{c.template}"

    for key <- ~w(application application-check company company-check),
        do: assert(has_element?(view, "#{give}-#{key}"))

    for {key, said, named_only?} <- [
          {"company-check", "list everyone in the company, and check which", false},
          {"application", "list only the people with a role in it, as far as", true}
        ] do
      view |> element("#{give}-#{key}") |> render_click()

      assert has_element?(view, "#template-people-state-#{c.template}", said)

      assert has_element?(view, "#flash-info", "only to a request that names it") ==
               named_only?

      # The one that stands is not offered again.
      refute has_element?(view, "#{give}-#{key}")
    end

    assert {:ok, %{agreement: %{list: :application, checks_capabilities: false}}} =
             TemplateEntries.people_agreement(
               Scope.for_person(c.administrator),
               c.application,
               c.template
             )
  end

  test "a person who loses the right meanwhile is refused and leaves the tab", c do
    {:ok, view, _html} = tab(c, c.binder)

    Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.binder, "ehos.registrar", {:application, c.application_id})

    {:ok, view, _html} =
      view
      |> add_entry(c)
      |> follow_redirect(log_in_person(c.conn, c.binder), ~p"/applications/#{c.application}")

    assert has_element?(view, "#flash-error", "It needs ehos.role_binding.manage over")
    refute has_element?(view, "#object-tab-previews")
    refute has_element?(view, "#template-entries")
  end

  test "a person who only deploys the application reads its service entries, and sets no entry",
       c do
    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator")

    conn = log_in_person(c.conn, deployer)
    {:ok, view, _html} = live(conn, ~p"/applications/#{c.application}")
    assert has_element?(view, "#object-tab-previews")

    {:ok, view, _html} =
      view
      |> element("#object-tab-previews")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/#{c.application}/previews")

    assert has_element?(view, "#service-entries")
    refute has_element?(view, "#template-entries")
    refute has_element?(view, "#service-entry-form")
  end

  test "a person who only registers the application has no environment templates' tab", c do
    registrar = person_fixture()
    bind_role(registrar, "ehos.registrar", {:application, c.application_id})

    conn = log_in_person(c.conn, registrar)
    {:ok, view, _html} = live(conn, ~p"/applications/#{c.application}")

    refute has_element?(view, "#object-tab-previews")

    # D-230: the tab's address sends them to the Overview, with no refusal recorded.
    assert {:error, {:live_redirect, %{to: overview}}} =
             live(conn, ~p"/applications/#{c.application}/previews")

    assert overview == ~p"/applications/#{c.application}"
    assert Ehos.Repo.get_by(Ehos.Audit.Event, action: "page.open") == nil
  end

  test "a person who only registers the application has no Secrets tab, whose address sends them to the Overview",
       c do
    registrar = person_fixture()
    bind_role(registrar, "ehos.registrar", {:application, c.application_id})

    conn = log_in_person(c.conn, registrar)
    {:ok, view, _html} = live(conn, ~p"/applications/#{c.application}")

    refute has_element?(view, "#object-tab-secrets")

    # D-230: the tab's address sends them to the Overview, with no refusal recorded.
    assert {:error, {:live_redirect, %{to: overview}}} =
             live(conn, ~p"/applications/#{c.application}/secrets")

    assert overview == ~p"/applications/#{c.application}"
    assert Ehos.Repo.get_by(Ehos.Audit.Event, action: "page.open") == nil
  end

  test "the environment template's page shows each reader what they may set, and counts the rest",
       c do
    admin = Scope.for_person(c.administrator)

    for person <- [c.tester, person_fixture()] do
      {:ok, _entry} =
        TemplateEntries.set_role_entry(
          admin,
          c.application,
          c.template,
          person.id,
          "#{c.application}.accountant"
        )
    end

    {:ok, _agreement} = TemplateEntries.agree_people(admin, c.application, c.template)
    count = "#template-entries-count-#{c.application}"
    agreed = "#template-entries-agreed-#{c.application}"

    # A people manager who manages every role binding sees both.
    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), ~p"/installation/templates/#{c.template}")

    assert has_element?(
             view,
             # #2386: the link opens the Previews tab on this environment template.
             "#template-entries-app-#{c.application} a[href='/applications/#{c.application}/previews?template=#{c.template}']",
             c.application
           )

    assert text(view, count) == "2"
    assert text(view, agreed) == "Yes"

    # Whoever manages the application's role bindings sees the count, not the agreement.
    {:ok, view, _html} =
      live(log_in_person(c.conn, c.binder), ~p"/installation/templates/#{c.template}")

    assert text(view, count) == "2"
    assert text(view, agreed) == ""
    refute has_element?(view, "#template-entries-others")

    # Whoever manages another application's sees how many hold them, not which.
    other = person_fixture()

    other_app =
      submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "#{c.application}x"))

    bind_role(other, "ehos.application_administrator", {:application, other_app.application_id})

    {:ok, view, _html} =
      live(log_in_person(c.conn, other), ~p"/installation/templates/#{c.template}")

    refute has_element?(view, "#template-entry-applications")

    assert has_element?(
             view,
             "#template-entries-others",
             "1 application has role entries, a standing people agreement or service entries here that you cannot see."
           )
  end

  # An application listed with no role entries would tell whoever manages its role bindings that
  # it holds the agreement they may not see.
  test "the environment template's page lists no application only for what the reader cannot see",
       c do
    {:ok, _agreement} =
      TemplateEntries.agree_people(Scope.for_person(c.administrator), c.application, c.template)

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.binder), ~p"/installation/templates/#{c.template}")

    refute has_element?(view, "#template-entries-app-#{c.application}")

    assert has_element?(
             view,
             "#template-entries-others",
             "1 application has role entries, a standing people agreement or service entries here that you cannot see."
           )
  end

  defp text(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()
end

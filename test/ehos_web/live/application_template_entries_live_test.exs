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
        ~p"/applications/#{c.application}?tab=template-defaults"
      )

  test "a person who manages its role bindings adds a role entry, sees who set it, and removes it",
       c do
    {:ok, view, _html} = tab(c, c.binder)

    assert has_element?(view, "#tab-template-defaults", "Environment templates")
    assert has_element?(view, "#no-role-entries-#{c.template}")
    # The roles offered are the application's, the people only people.
    assert has_element?(
             view,
             "#role-entry-role-#{c.template} option[value='#{c.application}.accountant']"
           )

    assert has_element?(view, "#role-entry-person-#{c.template} option[value='#{c.tester.id}']")
    # A standing people agreement is a people manager's, not shown to them.
    refute has_element?(view, "#template-people-#{c.template}")

    view
    |> form("#role-entry-form-#{c.template}",
      role_entry: %{person: c.tester.id, role: "#{c.application}.accountant"}
    )
    |> render_submit()

    assert has_element?(
             view,
             "#flash-info",
             "You added the role entry #{c.application}.accountant to the environment template #{c.template}."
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

    assert has_element?(view, "#flash-info", "You removed the role entry")
    assert has_element?(view, "#no-role-entries-#{c.template}")

    assert TemplateEntries.role_entries(Scope.for_person(c.binder), c.application, c.template) ==
             {:ok, []}
  end

  test "a people manager gives the standing people agreement and withdraws it", c do
    {:ok, view, _html} = tab(c, c.administrator)

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "No standing people agreement"
           )

    view |> element("#give-template-people-#{c.template}") |> render_click()

    assert has_element?(view, "#flash-info", "You gave the standing people agreement")

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "by #{c.administrator.email}"
           )

    view |> element("#withdraw-template-people-#{c.template}") |> render_click()

    assert has_element?(view, "#flash-info", "You withdrew the standing people agreement")

    assert has_element?(
             view,
             "#template-people-state-#{c.template}",
             "No standing people agreement"
           )

    assert TemplateEntries.people_agreement(
             Scope.for_person(c.administrator),
             c.application,
             c.template
           ) == {:ok, nil}
  end

  test "a role entry refused once the person no longer manages the role bindings is said", c do
    {:ok, view, _html} = tab(c, c.binder)

    Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.binder, "ehos.registrar", {:application, c.application_id})

    view
    |> form("#role-entry-form-#{c.template}",
      role_entry: %{person: c.tester.id, role: "#{c.application}.accountant"}
    )
    |> render_submit()

    assert has_element?(view, "#flash-error", "It needs ehos.role_binding.manage over")
    refute has_element?(view, "#role-entry-form-#{c.template}")
  end

  test "a person who only deploys the application has no environment templates' tab", c do
    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator")

    {:ok, view, _html} = live(log_in_person(c.conn, deployer), ~p"/applications/#{c.application}")
    refute has_element?(view, "#tab-template-defaults")

    render_patch(view, ~p"/applications/#{c.application}?tab=template-defaults")
    assert_patch(view, ~p"/applications/#{c.application}")
    refute has_element?(view, "#template-entries")
  end

  test "the environment template's page lists the applications that hold entries there", c do
    admin = Scope.for_person(c.administrator)

    {:ok, _entry} =
      TemplateEntries.set_role_entry(
        admin,
        c.application,
        c.template,
        c.tester.id,
        "#{c.application}.accountant"
      )

    {:ok, _agreement} = TemplateEntries.agree_people(admin, c.application, c.template)

    {:ok, view, _html} = live(log_in_person(c.conn, c.binder), ~p"/templates/#{c.template}")

    row = "#template-entries-app-#{c.application}"
    assert has_element?(view, "#{row} a[href*='tab=template-defaults']", c.application)
    assert has_element?(view, row, "Yes")
    refute has_element?(view, "#template-entries-others")

    # Someone who may set them for no application sees how many hold them, not which.
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    {:ok, view, _html} = live(log_in_person(c.conn, operator), ~p"/templates/#{c.template}")

    refute has_element?(view, "#template-entry-applications")

    assert has_element?(
             view,
             "#template-entries-others",
             "1 application has role entries or a standing people agreement here."
           )
  end
end

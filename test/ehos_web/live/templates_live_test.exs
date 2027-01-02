defmodule EhosWeb.TemplatesLiveTest do
  # Stage 8, step 1 (#468, D-98) in the console: the templates ephemeral environments are made from;
  # #986: one page for each template, its resources named when it is created, limits as fields, and
  # the applications that keep secret defaults on it.
  # Not async: a template's name and the default are unique across the installation, and two tests
  # holding their sandbox transactions open on the same name or both on a default wait on each
  # other's index entries until PostgreSQL finds a deadlock. Decisions themselves are short.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.Secrets.Secret

  @moduletag evidence: "D-98"

  setup %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{conn: log_in_person(conn, operator), operator: Scope.for_person(operator)}
  end

  # A secret default kept on `template` for `application`, as `Ehos.Secrets.set/5` leaves its row.
  defp keep_default(application, template, name) do
    Repo.insert!(%Secret{
      application_id: application.id,
      template_id: template.id,
      name: name,
      path: "templates/#{template.name}/#{application.name}/#{name}",
      current_version: 1
    })
  end

  test "creates a template with its resources, opens its page, makes it the default and removes it",
       %{conn: conn} do
    _trials = resource_fixture(name: "trials", serves: :non_production)
    _production = resource_fixture(name: "live", serves: :production)

    {:ok, view, _html} = live(conn, ~p"/installation/templates")
    assert has_element?(view, "#no-templates")

    view |> element("#new-template") |> render_click()
    assert_patch(view, ~p"/installation/templates/new")
    view |> element("#cancel-template") |> render_click()
    assert_patch(view, ~p"/installation/templates")
    refute has_element?(view, "#template-form")

    view |> element("#new-template") |> render_click()
    assert_patch(view, ~p"/installation/templates/new")
    new = view

    # Only resources serving non-production are offered (D-57), one choice for each kind of need.
    assert has_element?(new, "#template-form-resource-postgres option[value=trials]")
    refute has_element?(new, "#template-form-resource-postgres option[value=live]")

    {:ok, page, _html} =
      new
      |> form("#template-form",
        template: %{name: "standard", seed_profile: "demo", resources: %{postgres: "trials"}}
      )
      |> render_submit()
      |> follow_redirect(conn, ~p"/installation/templates/standard")

    assert has_element?(page, "#flash-info", "You created the environment template standard.")
    assert has_element?(page, "#template-binding-postgres", "trials")
    assert has_element?(page, "#template-seed-profile[value=demo]")
    refute has_element?(page, "#template-default")

    template = Templates.get_template_by_name("standard")
    assert template.quota == nil and template.limits == nil

    # Its resource is changed in place on its page.
    page |> element("#template-unbind-postgres") |> render_click()
    refute has_element?(page, "#template-binding-postgres")

    page |> form("#template-bind", binding: %{resource: "trials"}) |> render_submit()
    assert has_element?(page, "#template-binding-postgres", "trials")

    # A resource the form does not offer is refused under the choice.
    resource_fixture(name: "prod-db", serves: :production)

    render_submit(page, "bind", %{
      "binding" => %{"template" => "standard", "resource" => "prod-db"}
    })

    assert has_element?(page, "#template-bind-resource-errors", "only a resource that serves")

    render_submit(page, "bind", %{"binding" => %{"template" => "standard", "resource" => "none"}})

    assert has_element?(
             page,
             "#template-bind-resource-errors",
             "That resource is not registered."
           )

    refute has_element?(page, "#flash-error")

    # In a line under the row, and gone once another decision is made.
    assert has_element?(page, "#template-bind > #template-bind-resource-errors")
    page |> form("#template-general-form", general: %{seed_profile: "demo"}) |> render_submit()
    refute has_element?(page, "#template-bind-resource-errors")

    {:ok, view, _html} = live(conn, ~p"/installation/templates")
    row = "#templates-#{template.id}"
    assert has_element?(view, "#{row}-seed-profile", "demo")
    assert has_element?(view, "#{row}-secrets", "None")

    view |> element("#{row}-make-default") |> render_click()
    assert has_element?(view, "#{row}-default")

    {:ok, page, _html} =
      view
      |> element("#{row}-open")
      |> render_click()
      |> follow_redirect(conn, ~p"/installation/templates/standard")

    assert has_element?(page, "#template-default")

    {:ok, list, _html} =
      page
      |> element("#template-remove")
      |> render_click()
      |> follow_redirect(conn, ~p"/installation/templates")

    assert has_element?(list, "#flash-info", "You removed the environment template standard.")
    assert Templates.list_templates() == []
  end

  test "changes the seed profile and makes the template the default on its page, and says a profile that is not a word",
       %{conn: conn, operator: operator} do
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")

    page
    |> form("#template-general-form", general: %{seed_profile: "demo_small"})
    |> render_submit()

    assert has_element?(page, "#flash-info", "You saved the seed profile of standard.")
    assert %{seed_profile: "demo_small"} = Templates.get_template_by_name("standard")

    page
    |> form("#template-general-form", general: %{seed_profile: "Not A Word"})
    |> render_submit()

    assert has_element?(
             page,
             "#template-seed-profile-errors",
             "Check the seed profile: must be lowercase letters"
           )

    assert has_element?(page, "#template-seed-profile[value='Not A Word']")
    assert %{seed_profile: "demo_small"} = Templates.get_template_by_name("standard")

    # Emptied, it has none.
    page |> form("#template-general-form", general: %{seed_profile: ""}) |> render_submit()
    assert %{seed_profile: nil} = Templates.get_template_by_name("standard")

    refute has_element?(page, "#template-default")
    page |> element("#template-make-default") |> render_click()
    assert has_element?(page, "#template-default")
    assert has_element?(page, "#level-switcher-standard", "Default")
    refute has_element?(page, "#template-make-default")
    assert %{default: true} = Templates.get_template_by_name("standard")
  end

  test "saving the seed profile leaves the default where it is, though it moved after the page opened",
       %{conn: conn, operator: operator} do
    {:ok, _standard} = Templates.create(operator, %{"name" => "standard", "default" => true})
    {:ok, other} = Templates.create(operator, %{"name" => "other"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")

    {:ok, _other} = Templates.update(operator, other, %{"default" => true})

    page
    |> form("#template-general-form", general: %{seed_profile: "demo"})
    |> render_submit()

    # A crafted form's default is not the form's, and is left out too.
    render_hook(page, "general", %{
      "general" => %{"template" => "standard", "seed_profile" => "demo", "default" => "true"}
    })

    assert %{default: false, seed_profile: "demo"} = Templates.get_template_by_name("standard")
    assert %{default: true} = Templates.get_template_by_name("other")
  end

  test "a resource refused while the template is created leaves it made, and its page says why",
       %{conn: conn} do
    trials = resource_fixture(name: "trials", serves: :non_production)
    {:ok, new, _html} = live(conn, ~p"/installation/templates/new")

    # Its class changed after the form was opened (D-57).
    Repo.update!(Ecto.Changeset.change(trials, serves: :production))

    {:ok, page, _html} =
      new
      |> form("#template-form", template: %{name: "standard", resources: %{postgres: "trials"}})
      |> render_submit()
      |> follow_redirect(conn, ~p"/installation/templates/standard")

    assert has_element?(page, "#flash-error", "EHOS did not add all its resources")
    refute has_element?(page, "#template-binding-postgres")
  end

  test "a crafted creation binds only the kinds the form offers, each to a resource of that kind",
       %{conn: conn} do
    _trials = resource_fixture(name: "trials", serves: :non_production)
    {:ok, new, _html} = live(conn, ~p"/installation/templates/new")

    render_hook(new, "create", %{
      "template" => %{
        "name" => "crafted",
        "resources" => Map.new(1..50, &{"kind#{&1}", "trials"})
      }
    })

    assert %{bindings: []} = Templates.get_template_by_name("crafted")

    assert Repo.aggregate(
             from(e in Event, where: e.action == "environment_template.bind"),
             :count
           ) == 0
  end

  test "someone who may only see the templates reads a template's page and gets no form",
       %{conn: conn, operator: operator} do
    {:ok, template} =
      Templates.create(operator, %{
        "name" => "standard",
        "seed_profile" => "demo",
        "quota" => %{"pods" => "10"}
      })

    viewer_conn = log_in_person(conn, platform_viewer_fixture())
    {:ok, view, _html} = live(viewer_conn, ~p"/installation/templates")

    assert has_element?(view, "#templates-#{template.id}", "standard")
    refute has_element?(view, "#new-template")
    refute has_element?(view, "#templates-#{template.id}-make-default")
    refute has_element?(view, "#templates-#{template.id}-remove")

    {:ok, page, _html} = live(viewer_conn, ~p"/installation/templates/standard")
    assert has_element?(page, "#template-seed-profile-text", "demo")
    assert has_element?(page, "#template-quota-pods-text", "10")
    assert has_element?(page, "#template-limits-fields-memory-max-text", "1Gi")

    for form <- ~w(#template-general-form #template-bind #template-resources-button),
        do: refute(has_element?(page, form))

    refute has_element?(page, "#template-remove")
    refute has_element?(page, "#template-unbind-postgres")

    # A crafted change or save of theirs never shows them limits the template does not hold.
    for event <- ["resources_change", "resources"] do
      render_hook(page, event, %{
        "resources" => %{"template" => "standard", "limits" => %{"memory" => %{"max" => "99Gi"}}}
      })
    end

    assert has_element?(page, "#template-limits-fields-memory-max-text", "1Gi")
    assert has_element?(page, "#template-limits-fields-memory-whose", "the installation's")

    # Creating one leads back to the list.
    assert {:error, {:live_redirect, %{to: "/installation/templates"}}} =
             live(viewer_conn, ~p"/installation/templates/new")
  end

  @tag evidence: "D-161"
  test "a template that holds a role entry or a people agreement offers no removal it would refuse",
       %{conn: conn, operator: operator} do
    {:ok, entries} = Templates.create(operator, %{"name" => "entries"})
    {:ok, agreed} = Templates.create(operator, %{"name" => "agreed"})
    {:ok, free} = Templates.create(operator, %{"name" => "free"})
    application = Repo.insert!(%Application{name: "held1298"})
    person = person_fixture()

    Repo.insert!(%Ehos.Environments.TemplateRoleEntry{
      template_id: entries.id,
      application_id: application.id,
      person_id: person.id,
      role: "held1298.reader",
      set_by_id: operator.person.id
    })

    Repo.insert!(%Ehos.Environments.TemplatePeopleAgreement{
      list: :company,
      checks_capabilities: false,
      template_id: agreed.id,
      application_id: application.id,
      agreed_by_id: operator.person.id
    })

    {:ok, view, _html} = live(conn, ~p"/installation/templates")

    refute has_element?(view, "#templates-#{entries.id}-remove")
    refute has_element?(view, "#templates-#{agreed.id}-remove")
    assert has_element?(view, "#templates-#{free.id}-remove")

    for {template, offered?} <- [{entries, false}, {agreed, false}, {free, true}] do
      {:ok, page, _html} = live(conn, ~p"/installation/templates/#{template.name}")
      assert has_element?(page, "#template-remove") == offered?, "#{template.name}'s page"
    end
  end

  test "its old address leads to its page", %{conn: conn, operator: operator} do
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})

    assert {:error, {:live_redirect, %{to: "/installation/templates/standard"}}} =
             live(conn, ~p"/installation/templates/standard/edit")
  end

  test "a template removed while its page is open is said so, and the list shown",
       %{conn: conn, operator: operator} do
    {:ok, template} = Templates.create(operator, %{"name" => "standard"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")

    {:ok, _template} = Ehos.Secrets.remove_template(operator, template)

    {:ok, list, _html} =
      page
      |> form("#template-resources-form", resources: %{quota: %{"pods" => "2"}})
      |> render_submit()
      |> follow_redirect(conn, ~p"/installation/templates")

    assert has_element?(list, "#flash-error", EhosWeb.TemplatesLive.refusal(:not_found))
    assert has_element?(list, "#no-templates")
  end

  test "a template that is not there is said so, and the list shown", %{conn: conn} do
    assert {:error,
            {:live_redirect, %{to: "/installation/templates", flash: %{"error" => error}}}} =
             live(conn, ~p"/installation/templates/nothing")

    assert error == EhosWeb.TemplatesLive.refusal(:not_found)
  end

  test "a crafted removal by someone who may not is refused and recorded, named or not",
       %{conn: conn, operator: operator} do
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})

    {:ok, view, _html} =
      live(log_in_person(conn, platform_viewer_fixture()), ~p"/installation/templates")

    render_hook(view, "remove", %{"template" => "standard"})
    assert has_element?(view, "#flash-error", EhosWeb.TemplatesLive.refusal(:forbidden))
    assert EhosWeb.TemplatesLive.refusal(:forbidden) =~ "grants ehos.environment.manage."
    assert Templates.get_template_by_name("standard")

    render_hook(view, "remove", %{"template" => "nothing"})

    # By `name`, as the API records the same refusal.
    assert [%{details: %{"name" => "standard"}}, %{details: %{"name" => "nothing"}}] =
             Repo.all(
               from e in Event,
                 where: e.action == "environment_template.remove" and e.outcome == :refused,
                 order_by: e.occurred_at
             )
  end

  test "a crafted event without its fields is answered, not a crash",
       %{conn: conn, operator: operator} do
    {:ok, view, _html} = live(conn, ~p"/installation/templates")

    for {event, params} <- [
          {"create", %{}},
          {"bind", %{"binding" => "text"}},
          {"validate", %{"template" => "text"}},
          {"unbind", %{"template" => 1}},
          {"general", %{"general" => "text"}}
        ] do
      render_hook(view, event, params)
      assert has_element?(view, "#flash-error")
    end

    # A form's change that is not fields changes nothing.
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")
    render_hook(page, "resources_change", %{"resources" => %{"limits" => "text"}})
    render_hook(page, "resources_change", %{"other" => "text"})
    refute has_element?(page, "#flash-error")
    render_hook(page, "resources_change", %{"resources" => %{"limits" => %{"cpu" => "1"}}})
    assert has_element?(page, "#template-limits-fields-cpu-whose", "the installation's")
  end

  test "a crafted quota or limits that are not fields are refused as the field, not a crash",
       %{conn: conn, operator: operator} do
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")

    for quota <- ["lots", ["pods"]] do
      render_hook(page, "resources", %{
        "resources" => %{"template" => "standard", "quota" => quota}
      })

      assert has_element?(page, "#template-quota-errors", "Check the quota: is invalid.")
    end

    render_hook(page, "resources", %{
      "resources" => %{"template" => "standard", "quota" => %{"pods" => [-1]}}
    })

    assert has_element?(
             page,
             "#template-quota-errors",
             "Check the quota: pods is not a quantity."
           )

    render_hook(page, "resources", %{
      "resources" => %{"template" => "standard", "limits" => "lots"}
    })

    assert has_element?(page, "#template-limits-fields-errors", "Check the limits: is invalid.")

    render_hook(page, "resources", %{
      "resources" => %{
        "template" => "standard",
        "limits" => %{"memory" => %{"max" => %{"a" => "b"}}, "gpu" => %{"max" => "1"}}
      }
    })

    assert has_element?(
             page,
             "#template-limits-fields-errors",
             "a container's max.memory is not a quantity"
           )

    assert %{quota: nil, limits: nil} = Templates.get_template_by_name("standard")

    # A crafted creation's quota is not the form's, and is left out.
    {:ok, new, _html} = live(conn, ~p"/installation/templates/new")

    render_hook(new, "create", %{"template" => %{"name" => "crafted", "quota" => "lots"}})
    assert %{quota: nil} = Templates.get_template_by_name("crafted")
  end

  test "someone with no platform capability cannot open it", %{conn: conn} do
    assert {:error, {:redirect, _}} =
             live(log_in_person(conn, person_fixture()), ~p"/installation/templates")
  end

  test "gives a template a quota and limits as fields, changes them, and says why one above the ceiling is refused",
       %{conn: conn, operator: operator} do
    {:ok, template} = Templates.create(operator, %{"name" => "large"})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/large")

    # Each quota key beside the installation's value and the ceiling, requests first.
    assert has_element?(page, "#template-quota-row-pods", "Pods")
    assert has_element?(page, "#template-quota-row-pods", "20")
    assert has_element?(page, "#template-quota-pods[placeholder='6']")
    assert has_element?(page, "#template-limits-explained", "the ceiling of the installation")
    assert has_element?(page, "#template-resource-bindings-explained", "serve non-production")

    # A resource with no field given is the installation's, and shows its values.
    assert has_element?(page, "#template-limits-fields-memory-whose", "the installation's")
    assert has_element?(page, "#template-limits-fields-memory-max[placeholder='1Gi']")

    # Once one is typed it is the template's own, and an empty field there is not set.
    page
    |> form("#template-resources-form",
      resources: %{limits: %{"memory" => %{"max" => "2Gi"}}}
    )
    |> render_change()

    assert has_element?(page, "#template-limits-fields-memory-whose", "its own")
    assert has_element?(page, "#template-limits-fields-memory-default[placeholder='not set']")
    assert has_element?(page, "#template-limits-fields-cpu-whose", "the installation's")

    page
    |> form("#template-resources-form",
      resources: %{
        quota: %{"pods" => "10", "requests.cpu" => ""},
        limits: %{
          "cpu" => %{"defaultRequest" => "100m"},
          "memory" => %{"defaultRequest" => "128Mi", "default" => "256Mi", "max" => "2Gi"}
        }
      }
    )
    |> render_submit()

    assert has_element?(page, "#flash-info", "You saved the quota and limits of large.")

    assert %{quota: %{"pods" => "10"}, limits: limits} = Templates.get_template_by_name("large")

    assert limits == [
             %{
               "type" => "Container",
               "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
               "default" => %{"memory" => "256Mi"},
               "max" => %{"memory" => "2Gi"}
             }
           ]

    assert has_element?(page, "#template-quota-pods[value='10']")
    assert has_element?(page, "#template-limits-fields-memory-max[value='2Gi']")

    {:ok, list, _html} = live(conn, ~p"/installation/templates")
    row = "#templates-#{template.id}"
    assert has_element?(list, "#{row}-quota", "Pods 10")
    assert has_element?(list, "#{row}-limits", "its own")

    # Every field emptied gives the quota and limits back to the installation.
    page
    |> form("#template-resources-form",
      resources: %{
        quota: %{"pods" => ""},
        limits: %{
          "cpu" => %{"defaultRequest" => ""},
          "memory" => %{"defaultRequest" => "", "default" => "", "max" => ""}
        }
      }
    )
    |> render_submit()

    assert %{quota: nil, limits: nil} = Templates.get_template_by_name("large")

    page
    |> form("#template-resources-form", resources: %{quota: %{"pods" => "21"}})
    |> render_submit()

    assert has_element?(
             page,
             "#template-quota-errors",
             "Check the quota: pods is more than the ceiling's 20."
           )

    assert Templates.get_template_by_name("large").quota == nil

    # Saved, a field shows what is stored, not the text typed for it.
    page
    |> form("#template-resources-form", resources: %{limits: %{"memory" => %{"max" => " 1Gi "}}})
    |> render_change()

    page
    |> form("#template-resources-form", resources: %{limits: %{"memory" => %{"max" => " 1Gi "}}})
    |> render_submit()

    assert has_element?(page, "#flash-info", "You saved the quota and limits of large.")
    assert has_element?(page, "#template-limits-fields-memory-max[value='1Gi']")

    # Saved again as it is stored, too.
    page
    |> form("#template-resources-form", resources: %{limits: %{"memory" => %{"max" => " 1Gi "}}})
    |> render_change()

    page
    |> form("#template-resources-form", resources: %{limits: %{"memory" => %{"max" => " 1Gi "}}})
    |> render_submit()

    assert has_element?(page, "#template-limits-fields-memory-max[value='1Gi']")

    page
    |> form("#template-resources-form", resources: %{limits: %{"memory" => %{"max" => ""}}})
    |> render_submit()

    assert Templates.get_template_by_name("large").limits == nil

    # What was typed in the limits stays while the save is refused.
    page
    |> form("#template-resources-form",
      resources: %{quota: %{"pods" => "21"}, limits: %{"memory" => %{"max" => "2Gi"}}}
    )
    |> render_submit()

    assert has_element?(page, "#template-quota-errors", "pods is more than the ceiling's 20.")
    assert has_element?(page, "#template-limits-fields-memory-max[value='2Gi']")
    assert has_element?(page, "#template-limits-fields-memory-whose", "its own")
    assert Templates.get_template_by_name("large").limits == nil
  end

  test "limits of more than one item are shown as they are, and saving the quota keeps them",
       %{conn: conn, operator: operator} do
    item = %{"type" => "Container", "max" => %{"memory" => "1Gi"}}

    {:ok, _template} =
      Templates.create(operator, %{"name" => "items", "limits" => [item, item]})

    {:ok, page, _html} = live(conn, ~p"/installation/templates/items")
    assert has_element?(page, "#template-limits-items", "Only the API can set")
    refute has_element?(page, "#template-limits-fields")

    page
    |> form("#template-resources-form", resources: %{quota: %{"pods" => "10"}})
    |> render_submit()

    assert %{quota: %{"pods" => "10"}, limits: [^item, ^item]} =
             Templates.get_template_by_name("items")
  end

  test "a refusal of limits the fields cannot show is said in the flash", %{
    conn: conn,
    operator: operator
  } do
    item = %{"type" => "Container", "max" => %{"memory" => "1Gi"}}
    {:ok, _template} = Templates.create(operator, %{"name" => "items", "limits" => [item, item]})
    {:ok, page, _html} = live(conn, ~p"/installation/templates/items")

    page
    |> form("#template-resources-form", resources: %{quota: %{"limits.memory" => "512Mi"}})
    |> render_submit()

    assert has_element?(page, "#flash-error", "Check the limits:")
    refute has_element?(page, "#template-quota-errors")
  end

  describe "the applications that keep secret defaults on a template" do
    setup %{operator: operator} do
      {:ok, template} = Templates.create(operator, %{"name" => "standard"})
      alpha = Repo.insert!(%Application{name: "alpha986"})
      beta = Repo.insert!(%Application{name: "beta986"})
      keep_default(alpha, template, "smtp_password")
      keep_default(alpha, template, "api_key")
      keep_default(beta, template, "api_key")
      %{template: template, alpha: alpha}
    end

    test "are counted in the list, which offers no removal it would refuse",
         %{conn: conn, template: template} do
      {:ok, view, _html} = live(conn, ~p"/installation/templates")
      row = "#templates-#{template.id}"
      assert has_element?(view, "#{row}-secrets", "Values of 2 applications")
      refute has_element?(view, "#{row}-remove")
    end

    test "are named to whoever may list their secrets, and linked for whoever manages them",
         %{conn: conn, alpha: alpha} do
      # The platform operator deploys everywhere, so lists every application's, and manages none.
      {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")
      assert has_element?(page, "#template-secrets-app-alpha986", "2")
      assert has_element?(page, "#template-secrets-app-beta986", "1")
      refute has_element?(page, "#template-secrets-app-alpha986 a")
      refute has_element?(page, "#template-secrets-others")
      refute has_element?(page, "#template-remove")

      # An administrator of one application manages its secrets, and sees the other only counted.
      administrator = person_fixture()
      bind_role(administrator, "ehos.application_administrator", {:application, alpha.id})

      {:ok, page, _html} =
        live(log_in_person(conn, administrator), ~p"/installation/templates/standard")

      assert has_element?(
               page,
               ~s(#template-secrets-app-alpha986 a[href="/applications/alpha986/previews?template=standard"])
             )

      refute has_element?(page, "#template-secrets-app-beta986")
      assert has_element?(page, "#template-secrets-others", "1 application")

      # Someone who may list neither sees only how many keep them.
      {:ok, page, _html} =
        live(log_in_person(conn, platform_viewer_fixture()), ~p"/installation/templates/standard")

      refute has_element?(page, "#template-secret-applications")
      assert has_element?(page, "#template-secrets-others", "2 applications")
    end

    test "an application named as the section's own lines keeps a row of its own",
         %{conn: conn, template: template} do
      keep_default(Repo.insert!(%Application{name: "others"}), template, "api_key")
      {:ok, page, _html} = live(conn, ~p"/installation/templates/standard")
      assert has_element?(page, "#template-secrets-app-others", "1")
      refute has_element?(page, "#template-secrets-others")
    end

    test "none kept is said so", %{conn: conn, operator: operator} do
      {:ok, _template} = Templates.create(operator, %{"name" => "empty"})
      {:ok, page, _html} = live(conn, ~p"/installation/templates/empty")
      assert has_element?(page, "#template-secrets-none")
      assert has_element?(page, "#template-remove")
    end
  end
end

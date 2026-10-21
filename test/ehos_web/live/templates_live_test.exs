defmodule EhosWeb.TemplatesLiveTest do
  # Stage 8, step 1 (#468, D-98) in the console: the templates ephemeral environments are made from.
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
  alias Ehos.Audit.Event
  alias Ehos.Environments.Templates
  alias Ehos.Repo

  @moduletag evidence: "D-98"

  setup %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{conn: log_in_person(conn, operator), operator: Scope.for_person(operator)}
  end

  test "creates a template, names its resource, makes it the default and removes it",
       %{conn: conn} do
    resource = resource_fixture(name: "trials", serves: :non_production)
    _production = resource_fixture(name: "live", serves: :production)

    {:ok, view, _html} = live(conn, ~p"/templates")
    assert has_element?(view, "#no-templates")

    # The list opens the form on a page of its own, which goes back to the list once it creates.
    {:ok, view, _html} =
      view
      |> element("#new-template")
      |> render_click()
      |> follow_redirect(conn, ~p"/templates/new")

    {:ok, view, _html} =
      view
      |> form("#template-form", template: %{name: "standard", seed_profile: "demo"})
      |> render_submit()
      |> follow_redirect(conn, ~p"/templates")

    template = Templates.get_template_by_name("standard")
    row = "#templates-#{template.id}"
    assert has_element?(view, "#{row}-seed-profile", "demo")
    refute has_element?(view, "#{row}-default")

    # Its resources are named on its own page, where only those serving non-production are
    # offered (D-57).
    {:ok, edit, _html} =
      view
      |> element("#{row}-edit")
      |> render_click()
      |> follow_redirect(conn, ~p"/templates/standard/edit")

    assert has_element?(edit, "#template-bind-resource option[value=trials]")
    refute has_element?(edit, "#template-bind-resource option[value=live]")

    edit |> form("#template-bind", binding: %{resource: resource.name}) |> render_submit()
    assert has_element?(edit, "#template-binding-postgres", "trials")

    edit |> element("#template-unbind-postgres") |> render_click()
    refute has_element?(edit, "#template-binding-postgres")

    {:ok, view, _html} = live(conn, ~p"/templates")
    view |> element("#{row}-make-default") |> render_click()
    assert has_element?(view, "#{row}-default")

    view |> element("#{row}-remove") |> render_click()
    refute has_element?(view, row)
    assert Templates.list_templates() == []
  end

  test "someone who may only see the templates gets no form", %{conn: conn, operator: operator} do
    {:ok, template} = Templates.create(operator, %{"name" => "standard"})

    viewer_conn = log_in_person(conn, platform_viewer_fixture())
    {:ok, view, _html} = live(viewer_conn, ~p"/templates")

    assert has_element?(view, "#templates-#{template.id}", "standard")
    refute has_element?(view, "#new-template")
    refute has_element?(view, "#templates-#{template.id}-edit")
    refute has_element?(view, "#templates-#{template.id}-remove")

    # Its pages for changing them lead back to the list.
    for path <- [~p"/templates/new", ~p"/templates/standard/edit"] do
      assert {:error, {:live_redirect, %{to: "/templates"}}} = live(viewer_conn, path)
    end
  end

  test "a template removed while its page is open is said so, and the list shown",
       %{conn: conn, operator: operator} do
    {:ok, template} = Templates.create(operator, %{"name" => "standard"})
    {:ok, edit, _html} = live(conn, ~p"/templates/standard/edit")

    {:ok, _template} = Templates.remove(operator, template)

    {:ok, list, _html} =
      edit
      |> form("#template-resources-form", resources: %{quota: %{"pods" => "2"}})
      |> render_submit()
      |> follow_redirect(conn, ~p"/templates")

    assert has_element?(list, "#flash-error", EhosWeb.TemplatesLive.refusal(:not_found))
    assert has_element?(list, "#no-templates")
  end

  test "a template that is not there is said so, and the list shown", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/templates", flash: %{"error" => error}}}} =
             live(conn, ~p"/templates/nothing/edit")

    assert error == EhosWeb.TemplatesLive.refusal(:not_found)
  end

  test "a crafted removal by someone who may not is refused and recorded, named or not",
       %{conn: conn, operator: operator} do
    {:ok, _template} = Templates.create(operator, %{"name" => "standard"})

    {:ok, view, _html} = live(log_in_person(conn, platform_viewer_fixture()), ~p"/templates")

    render_hook(view, "remove", %{"template" => "standard"})
    assert has_element?(view, "#flash-error", EhosWeb.TemplatesLive.refusal(:forbidden))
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

  test "a crafted event without its fields is answered, not a crash", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/templates")

    for {event, params} <- [
          {"create", %{}},
          {"bind", %{"binding" => "text"}},
          {"validate", %{"template" => "text"}},
          {"unbind", %{"template" => 1}}
        ] do
      render_hook(view, event, params)
      assert has_element?(view, "#flash-error")
    end
  end

  test "a crafted quota that is not an object is refused as the field, not a crash", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/templates/new")

    for event <- ["validate", "create"], quota <- ["lots", ["pods"]] do
      render_hook(view, event, %{"template" => %{"name" => "crafted", "quota" => quota}})
      assert has_element?(view, "#template-quota-error", "is invalid")
    end

    # A value under a key the ceiling names that is not text is refused as not a quantity.
    for event <- ["validate", "create"], value <- [%{"a" => "b"}, [%{"a" => "b"}], [-1]] do
      render_hook(view, event, %{
        "template" => %{"name" => "crafted", "quota" => %{"pods" => value}}
      })

      assert has_element?(view, "#template-quota-error", "pods is not a quantity")
    end

    assert Templates.get_template_by_name("crafted") == nil
  end

  test "someone with no platform capability cannot open it", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(log_in_person(conn, person_fixture()), ~p"/templates")
  end

  test "gives a template a quota and limits, changes them, and says why one above the ceiling is refused",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/templates/new")

    view
    |> form("#template-form",
      template: %{
        name: "large",
        quota: %{"pods" => "10", "requests.cpu" => ""},
        limits:
          ~s([{"type": "Container", "defaultRequest": {"cpu": "100m", "memory": "128Mi"}, "default": {"memory": "256Mi"}, "max": {"memory": "2Gi"}}])
      }
    )
    |> render_submit()

    template = Templates.get_template_by_name("large")
    assert template.quota == %{"pods" => "10"}

    assert template.limits == [
             %{
               "type" => "Container",
               "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
               "default" => %{"memory" => "256Mi"},
               "max" => %{"memory" => "2Gi"}
             }
           ]

    {:ok, list, _html} = live(conn, ~p"/templates")
    row = "#templates-#{template.id}"
    assert has_element?(list, "#{row}-quota", "pods 10")
    assert has_element?(list, "#{row}-limits")

    {:ok, edit, _html} = live(conn, ~p"/templates/large/edit")
    assert has_element?(edit, "#template-resources-quota-pods[value='10']")
    assert has_element?(edit, "#template-limits-explained", "the installation's ceiling")
    assert has_element?(edit, "#template-resource-bindings-explained", "serving non-production")

    # Every field emptied gives the quota and limits back to the installation.
    edit
    |> form("#template-resources-form", resources: %{quota: %{"pods" => ""}, limits: ""})
    |> render_submit()

    assert has_element?(edit, "#flash-info", "large's quota and limits are saved.")
    assert %{quota: nil, limits: nil} = Templates.get_template_by_name("large")

    edit
    |> form("#template-resources-form", resources: %{quota: %{"pods" => "21"}})
    |> render_submit()

    assert render(edit) =~ "Its quota: pods is more than the ceiling&#39;s 20."
    assert Templates.get_template_by_name("large").quota == nil

    # In the creation form, the same reason is shown at the quota.
    {:ok, view, _html} = live(conn, ~p"/templates/new")

    view
    |> form("#template-form", template: %{name: "huge", quota: %{"pods" => "21"}})
    |> render_change()

    assert has_element?(view, "#template-quota-error", "pods is more than the ceiling")
  end
end

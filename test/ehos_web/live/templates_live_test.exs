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

    view
    |> form("#template-form", template: %{name: "standard", seed_profile: "demo"})
    |> render_submit()

    template = Templates.get_template_by_name("standard")
    row = "#templates-#{template.id}"
    assert has_element?(view, "#{row}-seed-profile", "demo")
    refute has_element?(view, "#{row}-default")

    # Only a resource serving non-production is offered (D-57).
    assert has_element?(view, "#{row}-bind-resource option[value=trials]")
    refute has_element?(view, "#{row}-bind-resource option[value=live]")

    view |> form("#{row}-bind", binding: %{resource: resource.name}) |> render_submit()
    assert has_element?(view, "#{row}-binding-postgres", "trials")

    view |> element("#{row}-make-default") |> render_click()
    assert has_element?(view, "#{row}-default")

    view |> element("#{row}-unbind-postgres") |> render_click()
    refute has_element?(view, "#{row}-binding-postgres")

    view |> element("#{row}-remove") |> render_click()
    refute has_element?(view, row)
    assert Templates.list_templates() == []
  end

  test "someone who may only see the templates gets no form", %{conn: conn, operator: operator} do
    {:ok, template} = Templates.create(operator, %{"name" => "standard"})

    {:ok, view, _html} = live(log_in_person(conn, platform_viewer_fixture()), ~p"/templates")

    assert has_element?(view, "#templates-#{template.id}", "standard")
    refute has_element?(view, "#template-form")
    refute has_element?(view, "#templates-#{template.id}-remove")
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
    {:ok, view, _html} = live(conn, ~p"/templates")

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
    {:ok, view, _html} = live(conn, ~p"/templates")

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

    row = "#templates-#{template.id}"
    assert has_element?(view, "#{row}-quota", "pods 10")
    assert has_element?(view, "#{row}-limits")

    # Every field emptied gives the quota and limits back to the installation.
    view
    |> form("#{row}-resources-form", resources: %{quota: %{"pods" => ""}, limits: ""})
    |> render_submit()

    assert has_element?(view, "#{row}-quota", "The installation's")
    assert %{quota: nil, limits: nil} = Templates.get_template_by_name("large")

    view
    |> form("#{row}-resources-form", resources: %{quota: %{"pods" => "21"}})
    |> render_submit()

    assert render(view) =~ "Its quota: pods is more than the ceiling&#39;s 20."
    assert Templates.get_template_by_name("large").quota == nil

    # In the creation form, the same reason is shown at the quota.
    view
    |> form("#template-form", template: %{name: "huge", quota: %{"pods" => "21"}})
    |> render_change()

    assert has_element?(view, "#template-quota-error", "pods is more than the ceiling")
  end
end

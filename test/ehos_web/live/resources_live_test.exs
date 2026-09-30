defmodule EhosWeb.ResourcesLiveTest do
  # D-54 and D-57 in the console: the register of resources, setting a resource's class once, and
  # the bindings on an environment's page.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Applications.Application
  alias Ehos.Environments
  alias Ehos.Environments.ClusterMock
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Resources.Resource

  @moduletag evidence: "D-54"

  setup :verify_on_exit!

  setup %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    stub(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    stub(ClusterMock, :environment_statuses, fn -> {:ok, %{}} end)
    %{conn: log_in_person(conn, operator), operator: Ehos.Accounts.Scope.for_person(operator)}
  end

  defp someone(conn), do: log_in_person(conn, person_fixture())

  describe "/resources" do
    test "lists every resource with its kind, version and class", %{conn: conn} do
      shared = resource_fixture(name: "shared", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/resources")

      assert has_element?(view, "#resources-#{shared.id}", "shared")
      assert has_element?(view, "#resources-#{shared.id}", "PostgreSQL 18")
      assert has_element?(view, "#resources-#{shared.id}-serves", "non-production")
      refute has_element?(view, "#resources-#{shared.id}-classify")
    end

    @tag evidence: "D-57"
    test "sets an unclassified resource's class, once", %{conn: conn} do
      resource = resource_fixture(serves: nil)

      {:ok, view, _html} = live(conn, ~p"/resources")

      view
      |> form("#resources-#{resource.id}-classify",
        resource: %{id: resource.id, serves: "production"}
      )
      |> render_submit()

      assert Repo.get!(Resource, resource.id).serves == :production
      assert has_element?(view, "#resources-#{resource.id}-serves", "production environments")
      refute has_element?(view, "#resources-#{resource.id}-classify")
    end

    test "shows the register, and no form, to someone who may not classify", %{conn: conn} do
      resource = resource_fixture(serves: nil)

      {:ok, view, _html} = live(someone(conn), ~p"/resources")

      assert has_element?(view, "#resources-#{resource.id}-serves", "Not set yet")
      refute has_element?(view, "#resources-#{resource.id}-classify")
    end

    test "says when nothing is registered", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/resources")
      assert has_element?(view, "#no-resources")
    end
  end

  describe "an environment's resources" do
    test "binds its default among the resources of its class", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      production = resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/environments/production")

      assert has_element?(view, "#default-resource", "None")
      assert has_element?(view, "#default-resource-form option[value='#{production.id}']")
      refute has_element?(view, "#default-resource-form option[value='#{other.id}']")

      view
      |> form("#default-resource-form", default: %{resource: production.id})
      |> render_submit()

      assert has_element?(view, "#default-resource", "prod-db")
    end

    @tag evidence: "D-57"
    test "refuses a resource across the line, even one the page did not offer", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/environments/production")

      render_submit(view, "bind_default", %{"default" => %{"resource" => other.id}})

      assert has_element?(view, "#flash-error", "Choose a resource")
      assert has_element?(view, "#default-resource", "None")
    end

    test "gives an application its own resource, and removes it", %{conn: conn} do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})
      own = resource_fixture(name: "ledger-db")

      {:ok, view, _html} = live(conn, ~p"/environments/production")
      assert has_element?(view, "#no-application-resources")

      view
      |> form("#application-resource-form", override: %{application: ledger.id, resource: own.id})
      |> render_submit()

      [binding] = Resources.bindings(environment)
      assert has_element?(view, "#overrides-#{binding.id}", "ledger_production")

      view |> element("#overrides-#{binding.id}-unbind") |> render_click()

      assert Resources.bindings(environment) == []
      assert has_element?(view, "#no-application-resources")
    end

    test "says why a binding was refused", %{conn: conn, operator: operator} do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})

      {:ok, binding} =
        Resources.bind_application(operator, environment, ledger, resource_fixture())

      Repo.update!(Ecto.Changeset.change(binding, used_at: DateTime.utc_now(:second)))

      {:ok, view, _html} = live(conn, ~p"/environments/production")

      assert has_element?(view, "#overrides-#{binding.id}-used")
      refute has_element?(view, "#overrides-#{binding.id}-unbind")

      render_click(view, "unbind", %{"id" => binding.id})
      assert has_element?(view, "#flash-error", "does not move")
    end

    test "shows the bindings, and no form, to someone who may not bind", %{conn: conn} do
      environment = environment_fixture(%{name: "production", type: "production"})
      default_binding_fixture(environment, resource_fixture(name: "prod-db"))

      {:ok, view, _html} = live(someone(conn), ~p"/environments/production")

      assert has_element?(view, "#default-resource", "prod-db")
      refute has_element?(view, "#default-resource-form")
      refute has_element?(view, "#application-resource-form")
    end
  end

  describe "creating an environment" do
    test "binds the default chosen with it", %{conn: conn} do
      stub(ClusterMock, :apply_environment, fn _environment -> :ok end)
      production = resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/environments")

      # The resources offered follow the type chosen (D-57).
      assert has_element?(view, "#environment-resource option[value='#{production.id}']")

      view
      |> form("#environment-form", environment: %{name: "review-1", type: "ephemeral"})
      |> render_change()

      assert has_element?(view, "#environment-resource option[value='#{other.id}']")
      refute has_element?(view, "#environment-resource option[value='#{production.id}']")

      view
      |> form("#environment-form",
        environment: %{name: "review-1", type: "ephemeral", resource: other.id}
      )
      |> render_submit()

      environment = Environments.get_environment_by_name("review-1")
      assert [%{resource_id: resource_id}] = Resources.bindings(environment)
      assert resource_id == other.id
      assert has_element?(view, "#flash-info", "Its default resource is test-db.")
    end
  end
end

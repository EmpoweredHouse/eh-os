defmodule EhosWeb.ResourcesLiveTest do
  # D-54 and D-57 in the console: the register of resources, setting a resource's class once, and
  # the bindings on an environment's page.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ecto.Query
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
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
    mock_environment_status_not_found()
    mock_environment_statuses({:ok, %{}})
    %{conn: log_in_person(conn, operator), operator: Scope.for_person(operator)}
  end

  defp someone(conn), do: log_in_person(conn, platform_viewer_fixture())

  describe "/installation/resources" do
    test "lists every resource with its kind, version and class", %{conn: conn} do
      shared = resource_fixture(name: "shared", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/installation/resources")

      assert has_element?(view, "#resources-#{shared.id}", "shared")
      assert has_element?(view, "#resources-#{shared.id}", "PostgreSQL 18")
      assert has_element?(view, "#resources-#{shared.id}-serves", "non-production")
      refute has_element?(view, "#resources-#{shared.id}-classify")
    end

    @tag evidence: "D-57"
    test "sets an unclassified resource's class, once", %{conn: conn} do
      resource = resource_fixture(serves: nil)

      {:ok, view, _html} = live(conn, ~p"/installation/resources")

      # Its row opens the form in the head of the list, which stays, and closes once it is set.
      view |> element("#resources-#{resource.id}-classify") |> render_click()
      assert has_element?(view, "#resources #classify-form")
      assert has_element?(view, "#resources-#{resource.id}")

      view
      |> form("#classify-form", resource: %{serves: "production"})
      |> render_submit()

      assert_patch(view, ~p"/installation/resources")
      assert Repo.get!(Resource, resource.id).serves == :production
      assert has_element?(view, "#resources-#{resource.id}-serves", "production environments")
      refute has_element?(view, "#resources-#{resource.id}-classify")
      refute has_element?(view, "#classify-form")
    end

    test "shows the register, and no form, to someone who may not classify", %{conn: conn} do
      resource = resource_fixture(serves: nil)

      {:ok, view, _html} = live(someone(conn), ~p"/installation/resources")

      assert has_element?(view, "#resources-#{resource.id}-serves", "Not set yet")
      refute has_element?(view, "#resources-#{resource.id}-classify")

      # The form's address takes them to the list's (#688).
      assert {:error, {:live_redirect, %{to: "/installation/resources"}}} =
               live(someone(conn), ~p"/installation/resources?#{[classify: resource.name]}")
    end

    test "offers no form for a resource whose class is set, or that is not there", %{conn: conn} do
      shared = resource_fixture(name: "shared", serves: :non_production)

      for name <- [shared.name, "nothing"] do
        assert {:error, {:live_redirect, %{to: "/installation/resources"}}} =
                 live(conn, ~p"/installation/resources?#{[classify: name]}")
      end
    end

    test "says when nothing is registered", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/resources")
      assert has_element?(view, "#resources-empty #no-resources")
    end
  end

  describe "an environment's resources" do
    test "binds its default among the resources of its class", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      production = resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      assert has_element?(view, "#default-resource", "None")
      assert has_element?(view, "#environment-resources-explained", "PostgreSQL data")

      # The page opens the form in its place, and shows again once it binds.
      view |> element("#new-default-resource") |> render_click()
      refute has_element?(view, "#environment-resources")
      assert has_element?(view, "#resource-setting-explained", "only resources that serve")
      assert has_element?(view, "#default-resource-form option[value='#{production.id}']")
      refute has_element?(view, "#default-resource-form option[value='#{other.id}']")

      view
      |> form("#default-resource-form", default: %{resource: production.id})
      |> render_submit()

      assert_patch(view, ~p"/installation/environments/production")
      assert has_element?(view, "#default-resource", "prod-db")
    end

    @tag evidence: "D-57"
    test "says under the resource why its form's choice is refused, and keeps the form", %{
      conn: conn
    } do
      environment_fixture(%{name: "production", type: "production"})
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} =
        live(conn, ~p"/installation/environments/production?#{[set: "default"]}")

      render_submit(view, "bind_default", %{"default" => %{"resource" => other.id}})

      assert has_element?(view, "#default_resource-errors", "can use only a resource that serves")
      assert has_element?(view, "#default-resource-form")
      refute has_element?(view, "#flash-error")
    end

    test "refuses, and records, a resource across the line the page did not offer", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      render_submit(view, "bind_default", %{"default" => %{"resource" => other.id}})

      assert has_element?(view, "#flash-error", "can use only a resource that serves")
      assert has_element?(view, "#default-resource", "None")

      assert [%{outcome: :refused, reason: "across_the_line"}] =
               Repo.all(from e in Event, where: e.action == "resource.bind")

      render_submit(view, "bind_default", %{"default" => %{"resource" => "not-an-id"}})
      assert has_element?(view, "#flash-error", "Choose a resource")

      # A form's value may be a list or a map, as a crafted request sends it: nothing crashes.
      render_submit(view, "bind_default", %{"default" => %{"resource" => ["x"]}})
      assert has_element?(view, "#flash-error", "Choose a resource")

      render_submit(view, "bind_application", %{
        "override" => %{"application" => %{"x" => "y"}, "resource" => ["x"]}
      })

      assert has_element?(view, "#flash-error", "no longer exists")
      render_click(view, "unbind", %{"id" => ["x"]})
      assert has_element?(view, "#flash-error", "That resource binding no longer exists.")
    end

    # D-58: a default binding names the environment, so it must be removable where it is shown.
    test "removes the default, after which the environment can be removed", %{conn: conn} do
      mock_delete_environment("review-p")
      environment = environment_fixture(%{name: "review-p"})

      default_binding_fixture(
        environment,
        resource_fixture(name: "test-db", serves: :non_production)
      )

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-p")

      view |> element("#unbind-default") |> render_click()

      assert has_element?(view, "#default-resource", "None")
      assert Resources.bindings(environment) == []

      view |> form("#remove-environment", remove: %{confirm: "review-p"}) |> render_submit()
      assert Environments.get_environment_by_name("review-p") == nil
    end

    test "gives an application its own resource, and removes it", %{conn: conn} do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})
      own = resource_fixture(name: "ledger-db")

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      assert has_element?(
               view,
               "#application-resources_empty:only-child #no-application-resources"
             )

      view |> element("#new-application-resource") |> render_click()

      view
      |> form("#application-resource-form", override: %{application: ledger.id, resource: own.id})
      |> render_submit()

      assert_patch(view, ~p"/installation/environments/production")
      [binding] = Resources.bindings(environment)
      assert has_element?(view, "#overrides-#{binding.id}", "ehos_ledger_production")

      # Its confirmation says what the next deployment gets: a refusal with no default resource.
      unbind = "#overrides-#{binding.id}-unbind"
      assert has_element?(view, ~s(#{unbind}[data-confirm*="There is no default resource"]))
      default_binding_fixture(environment, resource_fixture(name: "shared-db"))
      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")
      assert has_element?(view, ~s(#{unbind}[data-confirm*="uses the default resource"]))

      view |> element(unbind) |> render_click()

      refute Enum.any?(Resources.bindings(environment), &(&1.id == binding.id))

      assert has_element?(
               view,
               "#application-resources_empty:only-child #no-application-resources"
             )
    end

    # #1682 (D-170): the data of a database outside, dropped on purpose by its administrator.
    test "starts an application again without data on a database outside", %{
      conn: conn,
      operator: operator
    } do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})
      outside = resource_fixture(provider: "external")
      inside = resource_fixture()
      kept = Repo.insert!(%Application{name: "kept"})

      {:ok, binding} = Resources.bind_application(operator, environment, ledger, outside)
      {:ok, other} = Resources.bind_application(operator, environment, kept, inside)
      now = DateTime.utc_now(:second)

      for b <- [binding, other],
          do: Repo.update!(Ecto.Changeset.change(b, used_at: now, data_ready_at: now))

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      button = "#overrides-#{binding.id}-data-dropped"
      assert has_element?(view, ~s(#{button}[data-confirm*="dropped the schema"]))
      refute has_element?(view, "#overrides-#{other.id}-data-dropped")

      assert view |> element(button) |> render_click() =~ "makes its schema again, empty"
      refute Repo.get!(Resources.Binding, binding.id).data_ready_at
      refute has_element?(view, button)
    end

    # The page's lists are not rendered while a form is open, so what was streamed then is gone.
    test "lists each application's resource again when a form is left", %{
      conn: conn,
      operator: operator
    } do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})

      {:ok, binding} =
        Resources.bind_application(operator, environment, ledger, resource_fixture())

      {:ok, view, _html} =
        live(conn, ~p"/installation/environments/production?#{[set: "application"]}")

      assert has_element?(view, "#application-resource-form")

      view |> element("#back-to-environment") |> render_click()

      assert_patch(view, ~p"/installation/environments/production")
      assert has_element?(view, "#overrides-#{binding.id}")
    end

    # #688: a form's address, for someone it is not offered to, is the page's, whose bindings are
    # read once (#699).
    test "takes a form's address not offered to the page's, reading the bindings once", %{
      conn: conn
    } do
      environment_fixture(%{name: "review-v"})
      mock_environment_status_not_found()

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/review-v"
        )

      {_html, read} =
        Ehos.Queries.made_by(view.pid, fn ->
          render_patch(view, ~p"/installation/environments/review-v?#{[set: "default"]}")
        end)

      assert_patch(view, ~p"/installation/environments/review-v")
      assert Enum.count(read, &(&1 == "resource_bindings")) == 1
    end

    # #688: a form whose capability is gone goes back to the page, not refused again and again.
    test "leaves a resource's form once its capability is gone", %{conn: conn, operator: operator} do
      environment_fixture(%{name: "production", type: "production"})
      production = resource_fixture(name: "prod-db")

      {:ok, view, _html} =
        live(conn, ~p"/installation/environments/production?#{[set: "default"]}")

      assert has_element?(view, "#default-resource-form")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^operator.person.id
      )

      view
      |> form("#default-resource-form", default: %{resource: production.id})
      |> render_submit()

      assert_patch(view, ~p"/installation/environments/production")
      assert has_element?(view, "#flash-error")
      refute has_element?(view, "#resource-setting")
      refute has_element?(view, "#new-default-resource")
    end

    test "says under the class why a class that is neither is refused", %{conn: conn} do
      resource = resource_fixture(serves: nil)
      {:ok, view, _html} = live(conn, ~p"/installation/resources?#{[classify: resource.name]}")

      render_submit(view, "classify", %{
        "resource" => %{"id" => resource.id, "serves" => "everything"}
      })

      assert has_element?(view, "#classify-serves-errors", "production environments or")
      refute has_element?(view, "#flash-error")
      assert Repo.get!(Resource, resource.id).serves == nil

      # Another reason is said in the flash, and the class's reason is gone.
      render_submit(view, "classify", %{"resource" => %{"id" => Ecto.UUID.generate()}})
      assert has_element?(view, "#flash-error", "not registered")
      refute has_element?(view, "#classify-serves-errors")

      # Another resource's form opens with nothing said of this one.
      other = resource_fixture(serves: nil)
      render_patch(view, ~p"/installation/resources?#{[classify: other.name]}")
      refute has_element?(view, "#classify-serves-errors")
    end

    test "leaves the class form when the class was set meanwhile", %{
      conn: conn,
      operator: operator
    } do
      resource = resource_fixture(serves: nil)
      {:ok, view, _html} = live(conn, ~p"/installation/resources?#{[classify: resource.name]}")

      {:ok, _} = Resources.classify(operator, resource, "non_production")
      view |> form("#classify-form", resource: %{serves: "production"}) |> render_submit()

      assert_patch(view, ~p"/installation/resources")
      assert has_element?(view, "#flash-error", "already set")
      assert has_element?(view, "#resources-#{resource.id}-serves", "non-production")
    end

    # A deployment's update while a form stands in the page's place is not read into the list it
    # hides; the page answers it, and shows what is deployed when the form is left.
    test "answers a deployment's update while a form is open, and shows the page when left", %{
      conn: conn
    } do
      environment = environment_fixture(%{name: "review-u"})
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      resource_fixture(name: "trial-db", serves: :non_production)

      mock_apply_application_ok()

      mock_apply_deployment_ok()

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-u?#{[set: "default"]}")

      # #699: deployed while the form is open, which the list behind it does not take in.
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      image = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

      {:ok, deployment} =
        Ehos.Deployments.deploy(
          Scope.for_person(administrator),
          environment,
          image,
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
        )

      send(view.pid, {Ehos.Deployments, :moved, deployment})
      assert has_element?(view, "#default-resource-form")
      refute has_element?(view, "#deployed-ledger")

      view |> element("#back-to-environment") |> render_click()
      assert_patch(view, ~p"/installation/environments/review-u")
      assert has_element?(view, "#deployed-ledger", image)
    end

    test "goes to the environments when the environment was removed while its form was open",
         %{conn: conn, operator: operator} do
      mock_delete_environment("review-p")
      environment = environment_fixture(%{name: "review-p"})
      trial = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-p?#{[set: "default"]}")
      {:ok, _} = Ehos.EnvironmentLifecycle.remove(operator, environment, "review-p")

      view
      |> form("#default-resource-form", default: %{resource: trial.id})
      |> render_submit()

      assert_redirect(view, ~p"/installation/environments")
    end

    test "leaves a resource's class form once its capability is gone", %{
      conn: conn,
      operator: operator
    } do
      resource = resource_fixture(serves: nil)

      {:ok, view, _html} = live(conn, ~p"/installation/resources?#{[classify: resource.name]}")
      assert has_element?(view, "#classify-form")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^operator.person.id
      )

      view |> form("#classify-form", resource: %{serves: "production"}) |> render_submit()

      assert_patch(view, ~p"/installation/resources")
      assert has_element?(view, "#flash-error")
      refute has_element?(view, "#resources-#{resource.id}-classify")
    end

    test "says why a binding was refused", %{conn: conn, operator: operator} do
      environment = environment_fixture(%{name: "production", type: "production"})
      ledger = Repo.insert!(%Application{name: "ledger"})

      {:ok, binding} =
        Resources.bind_application(operator, environment, ledger, resource_fixture())

      Repo.update!(Ecto.Changeset.change(binding, used_at: DateTime.utc_now(:second)))

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      assert has_element?(view, "#overrides-#{binding.id}-used")
      refute has_element?(view, "#overrides-#{binding.id}-unbind")

      render_click(view, "unbind", %{"id" => binding.id})
      assert has_element?(view, "#flash-error", "You cannot change or remove it.")
    end

    test "shows the default, and no form and no application, to someone who may not bind", %{
      conn: conn,
      operator: operator
    } do
      environment = environment_fixture(%{name: "production", type: "production"})
      default_binding_fixture(environment, resource_fixture(name: "prod-db"))
      ledger = Repo.insert!(%Application{name: "ledger"})

      {:ok, _binding} =
        Resources.bind_application(operator, environment, ledger, resource_fixture())

      {:ok, view, _html} = live(someone(conn), ~p"/installation/environments/production")

      assert has_element?(view, "#default-resource", "prod-db")
      refute has_element?(view, "#unbind-default")
      refute has_element?(view, "#new-default-resource")
      refute has_element?(view, "#new-application-resource")

      # The forms' addresses take them to the page's (#688).
      for set <- ["default", "application"] do
        assert {:error, {:live_redirect, %{to: "/installation/environments/production"}}} =
                 live(someone(conn), ~p"/installation/environments/production?#{[set: set]}")
      end

      # The list of applications needs ehos.application.register; their bindings here do too.
      refute has_element?(view, "#application-resources")
      refute render(view) =~ "ehos_ledger_production"

      # A binding asked for all the same is refused, and recorded.
      render_submit(view, "bind_application", %{
        "override" => %{"application" => ledger.id, "resource" => resource_fixture().id}
      })

      assert has_element?(view, "#flash-error", "grants ehos.resource.manage")

      assert %{outcome: :refused, reason: "forbidden"} =
               Repo.one(
                 from e in Event,
                   where: e.action == "resource.bind" and e.outcome == :refused
               )
    end
  end

  describe "creating an environment" do
    test "binds the default chosen with it", %{conn: conn} do
      mock_apply_environment_ok()
      production = resource_fixture(name: "prod-db")
      other = resource_fixture(name: "test-db", serves: :non_production)

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      # Only what serves production is offered to a production environment (D-57); an ephemeral
      # one takes its defaults from its template (D-98).
      assert has_element?(view, "#environment-resource option[value='#{production.id}']")
      refute has_element?(view, "#environment-resource option[value='#{other.id}']")

      view
      |> form("#environment-form",
        environment: %{name: "eu", type: "production", resource: production.id}
      )
      |> render_submit()

      environment = Environments.get_environment_by_name("eu")
      assert [%{resource_id: resource_id}] = Resources.bindings(environment)
      assert resource_id == production.id
      assert has_element?(view, "#flash-info", "Its default resource is prod-db.")
    end
  end

  describe "refusals" do
    test "each reason a decision is refused for is said in words" do
      for reason <- [
            :forbidden,
            :already_set,
            :invalid,
            :not_found,
            :not_classified,
            :across_the_line,
            :used,
            :schema_taken,
            :schema_too_long,
            :schema_too_long_elsewhere,
            {:schema_too_long_elsewhere, ["review-1"]},
            :schema_reserved,
            Ecto.Changeset.change(%Resource{})
          ] do
        assert EhosWeb.ResourcesLive.refusal(reason) =~ ~r/\w+/
      end
    end

    test "setting a class another person set meanwhile says it is set", %{conn: conn} do
      resource = resource_fixture(serves: nil)
      {:ok, view, _html} = live(conn, ~p"/installation/resources")

      Repo.update!(
        Ecto.Changeset.change(resource,
          serves: :production,
          serves_set_at: DateTime.utc_now(:second)
        )
      )

      render_submit(view, "classify", %{
        "resource" => %{"id" => resource.id, "serves" => "non_production"}
      })

      assert has_element?(view, "#flash-error", "already set")
      assert has_element?(view, "#resources-#{resource.id}-serves", "production environments")
    end

    # D-39: a crafted request that names a resource is a decision like the form's: its capability
    # is checked, and its refusal recorded.
    test "a classification sent without its fields is refused, recorded, and crashes nothing", %{
      conn: conn
    } do
      resource = resource_fixture(serves: nil)
      {:ok, view, _html} = live(conn, ~p"/installation/resources")

      render_submit(view, "classify", %{"resource" => %{"id" => resource.id}})
      assert has_element?(view, "#flash-error", "production environments or non-production")

      assert [%{outcome: :refused, reason: "invalid"}] =
               Repo.all(from e in Event, where: e.action == "resource.classify")

      render_submit(view, "classify", %{})
      assert has_element?(view, "#flash-error", "not registered")

      render_submit(view, "classify", %{"resource" => "x"})
      assert has_element?(view, "#flash-error", "not registered")

      # Someone who may not classify is refused for that, whatever the request lacks.
      {:ok, view, _html} = live(someone(conn), ~p"/installation/resources")
      render_submit(view, "classify", %{"resource" => %{"id" => resource.id}})
      assert has_element?(view, "#flash-error", "grants ehos.resource.manage")
      assert Repo.get!(Resource, resource.id).serves == nil
    end

    test "a binding's event sent without its fields crashes nothing", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")

      render_submit(view, "bind_default", %{})
      assert has_element?(view, "#flash-error", "Choose a resource")

      render_submit(view, "bind_application", %{"override" => %{"resource" => "x"}})
      assert has_element?(view, "#flash-error", "no longer exists")

      render_click(view, "unbind", %{})
      assert has_element?(view, "#flash-error", "That resource binding no longer exists.")
    end

    test "the creation form takes only text as its resource", %{conn: conn} do
      mock_apply_environment_ok()
      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      render_change(view, "validate", %{
        "environment" => %{
          "name" => "review-2",
          "type" => "production",
          "resource" => %{"x" => 1}
        }
      })

      assert has_element?(view, "#environment-form")

      render_submit(view, "create", %{
        "environment" => %{"name" => "review-2", "type" => "production", "resource" => false}
      })

      assert Environments.get_environment_by_name("review-2")
      assert has_element?(view, "#flash-info", "The operator now makes its namespace.")
    end

    test "a resource that is not registered is said to be so", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/resources")

      render_submit(view, "classify", %{
        "resource" => %{"id" => Ecto.UUID.generate(), "serves" => "production"}
      })

      assert has_element?(view, "#flash-error", "not registered")
    end

    test "an application's binding refused is said, and a binding elsewhere is not removed", %{
      conn: conn,
      operator: operator
    } do
      environment_fixture(%{name: "production", type: "production"})
      elsewhere = environment_fixture(%{name: "production-us", type: "production"})
      long = Repo.insert!(%Application{name: String.duplicate("a", 50)})
      ledger = Repo.insert!(%Application{name: "ledger"})
      resource = resource_fixture()
      {:ok, other} = Resources.bind_application(operator, elsewhere, ledger, resource)

      {:ok, view, _html} =
        live(conn, ~p"/installation/environments/production?#{[set: "application"]}")

      view
      |> form("#application-resource-form",
        override: %{application: long.id, resource: resource.id}
      )
      |> render_submit()

      assert has_element?(view, "#override_resource-errors", "longer than 57 characters")

      render_submit(view, "bind_application", %{
        "override" => %{"application" => Ecto.UUID.generate(), "resource" => resource.id}
      })

      assert has_element?(view, "#override_application-errors", "no longer exists")

      render_click(view, "unbind", %{"id" => other.id})
      assert has_element?(view, "#flash-error", "That resource binding no longer exists.")
      assert Resources.get_binding(other.id)
    end

    # D-63: fits here, but not in the other environment, which the refusal names.
    test "an application's first binding refused for another environment names it", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})
      long = environment_fixture(%{name: String.duplicate("e", 40), type: "production"})
      application = Repo.insert!(%Application{name: String.duplicate("a", 20)})
      resource = resource_fixture()

      {:ok, view, _html} =
        live(conn, ~p"/installation/environments/production?#{[set: "application"]}")

      view
      |> form("#application-resource-form",
        override: %{application: application.id, resource: resource.id}
      )
      |> render_submit()

      assert has_element?(
               view,
               "#override_resource-errors",
               "longer than 57 characters in #{long.name}."
             )
    end
  end

  defp mock_environment_statuses(statuses),
    do: stub(ClusterMock, :environment_statuses, fn -> statuses end)

  defp mock_delete_environment(name),
    do: stub(ClusterMock, :delete_environment, fn ^name -> :ok end)
end

defmodule EhosWeb.OutsideDatabaseNotesLiveTest do
  # D-170 in the console: where a person binds a database outside the installation, binds a data
  # role for an environment bound to one, or looks for its data sessions, the page says that EHOS
  # opens no data session there; and a deployment's page says why it waits for its data there.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Environments.Templates

  @moduletag evidence: "D-170"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    environment = environment_fixture()
    outside = resource_fixture(provider: "external", serves: :non_production)
    default_binding_fixture(environment, outside)

    stub(Ehos.Resources.ClusterMock, :resource_object, fn _name ->
      {:ok, ehos_resource_object(outside, :fit)}
    end)

    stub(Ehos.Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    stub(Ehos.Environments.ClusterMock, :environment_statuses, fn -> {:ok, %{}} end)
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    name = "books#{System.unique_integer([:positive])}"
    admin = Scope.for_person(administrator)
    {:ok, _deployment} = Deployments.deploy(admin, environment, @image, manifest(name))

    %{
      administrator: administrator,
      admin: admin,
      application: Applications.get_application_by_name(name),
      environment: environment,
      outside: outside
    }
  end

  test "an environment's resources say what a database outside means, before and after", c do
    conn = log_in_person(c.conn, c.administrator)

    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{c.environment.name}")
    assert has_element?(view, "#environment-outside-notice", c.outside.name)

    {:ok, view, _html} =
      live(conn, ~p"/installation/environments/#{c.environment.name}?set=default")

    assert has_element?(view, "#resource-outside-notice", "EHOS opens no data session")

    assert has_element?(
             view,
             ~s|#default-resource-form option[value="#{c.outside.id}"]|,
             "(outside the installation)"
           )
  end

  test "an environment template's resources say it before a person binds one", c do
    {:ok, template} =
      Templates.create(c.admin, %{"name" => "t-#{System.unique_integer([:positive])}"})

    {:ok, view, _html} =
      c.conn
      |> log_in_person(c.administrator)
      |> live(~p"/installation/templates/#{template.name}")

    assert has_element?(view, "#template-outside-notice", c.outside.name)
    assert has_element?(view, "#template-bind-resource option", "outside the installation")
  end

  test "binding a data role says that it opens nothing where the database is outside", c do
    {:ok, view, _html} =
      c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{c.administrator.id}?new")

    scope = "application:#{c.application.id}:#{c.environment.id}"
    view |> form("#bind-form", binding: %{scope: scope}) |> render_change()
    refute has_element?(view, "#binding-outside-notice")

    # A role that grants no data capability opens nothing to say.
    view
    |> form("#bind-form", binding: %{scope: scope, roles: ["ehos.registrar"]})
    |> render_change()

    refute has_element?(view, "#binding-outside-notice")

    view
    |> form("#bind-form", binding: %{scope: scope, roles: ["ehos.data_reader"]})
    |> render_change()

    assert has_element?(view, "#binding-outside-notice", c.environment.name)
  end

  test "an application's tab says where its data sessions would be, and why it waits", c do
    expect(Ehos.Deployments.ClusterMock, :deployment_data_ready, 2, fn _name ->
      {:ok,
       %{
         "type" => "DataReady",
         "status" => "False",
         "reason" => "ResourceNotFit",
         "message" => "The check of the database does not pass."
       }}
    end)

    {:ok, view, _html} =
      c.conn
      |> log_in_person(c.administrator)
      |> live(~p"/applications/#{c.application.name}/environments/#{c.environment.name}")

    schema = Ehos.Resources.schema_name(c.application.name, c.environment.name)
    assert has_element?(view, "#data-sessions-outside", "#{schema}_read")
    refute has_element?(view, "#data-sessions-list")

    assert has_element?(view, "#in-force-waiting", "does not pass its check")
    assert has_element?(view, "#in-force-waiting-message", "The check of the database")
  end

  defp manifest(name) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("ehos_yaml", "ehos.yaml/v2")
    |> Jason.encode!()
  end
end

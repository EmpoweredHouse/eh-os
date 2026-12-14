defmodule EhosWeb.ApplicationLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-32"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    environment = environment_fixture(%{name: "staging"})

    %{
      conn: log_in_person(conn, administrator),
      scope: Scope.for_person(administrator),
      version: version,
      environment: environment,
      application: Applications.get_application_by_name("office")
    }
  end

  # #1689: a person's own record shows a refused row's application to whoever may open this page.
  test "is opened with the capabilities that show an application in a person's own record" do
    assert EhosWeb.ApplicationLive.__authorize__() ==
             {Ehos.Authority.application_page(), :within_application}
  end

  # D-135: each version lists the hosts outside the installation it lets the workload reach.
  @tag evidence: "D-135"
  test "lists each version's hosts outside the installation, none for a version naming none", %{
    conn: conn,
    scope: scope,
    version: version
  } do
    {:ok, ledger, _} =
      Applications.submit_manifest(
        scope,
        File.read!("test/support/fixtures/manifests/ledger.v2.json")
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [%{"host" => "registry.example.org"}])
        |> rename_manifest_v2("registry-user")
        |> Jason.encode!()
      )

    {:ok, view, _html} = live(conn, ~p"/applications/registry-user/access")
    assert has_element?(view, "#versions-#{ledger.id}", "registry.example.org:443")

    {:ok, view, _html} = live(conn, ~p"/applications/office/access")
    refute has_element?(view, "#versions-#{version.id}", ".example.org")
  end

  test "shows each environment with nothing in force, and the versions", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office/access")

    assert has_element?(view, "#environments-#{environment.id}", "none")
    assert has_element?(view, "#versions-#{version.id} [title='#{version.digest}']")

    # #758, #1129: each table says what it is.
    assert has_element?(view, "#roles-explained", "through a role binding")

    assert has_element?(view, "#versions-explained", "what changed from the version before it")

    assert has_element?(view, "#versions-#{version.id}", "office.accountant")

    # #177: each role's capabilities by the label the manifest gives whoever binds it, folded
    # under the role's line, which counts them (#710).
    role = ~s(#versions-#{version.id} details.role[data-role="office.accountant"])
    assert has_element?(view, role <> " > summary", "2 capabilities")
    refute has_element?(view, role <> "[open]")
    capability = role <> ~s( [data-capability="office.retrigger_verification"])

    assert has_element?(view, capability, "Ponowienie weryfikacji rejestrowej")
    assert has_element?(view, capability <> ~s( .capability-kind[data-kind="command"]))
  end

  # D-230: each tab is a LiveView of its own, which its link opens and which reads its own lists.
  test "opens the versions from an environment's page by the tab Access", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} =
      live(conn, ~p"/applications/office/environments/#{environment.name}")

    refute has_element?(view, "#versions-#{version.id}")

    {:ok, view, _html} =
      view
      |> element("#object-tab-access")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/office/access")

    assert has_element?(view, "#versions-#{version.id}")
    assert has_element?(view, "#environments-#{environment.id}")
  end

  @tag evidence: "D-31"
  test "an administrator of another application is sent away", %{application: application} do
    other = person_fixture()
    payroll = Ehos.Repo.insert!(%Applications.Application{name: "payroll4"})
    bind_role(other, "ehos.application_administrator", {:application, payroll.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/#{application.name}")

    assert {:ok, _view, _html} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/payroll4")
  end

  test "an application that does not exist is named only to someone who could see it", %{
    conn: conn
  } do
    assert {:error, {:redirect, %{to: "/applications", flash: flash}}} =
             live(conn, ~p"/applications/nothing")

    assert flash["error"] == "No application is named nothing."

    stranger = person_fixture()

    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             build_conn() |> log_in_person(stranger) |> live(~p"/applications/nothing")

    assert flash["error"] =~ "ehos.application.register"
  end

  # #152: a name no application can have is not found, and not looked up. One holding a NUL is
  # refused before that, as any text PostgreSQL cannot hold (D-49).
  test "a name no application can have is not found", %{conn: conn} do
    for name <- ["OfficeApp", "the_office", String.duplicate("a", 64)] do
      assert {:error, {:redirect, %{to: "/applications", flash: flash}}} =
               live(conn, ~p"/applications/#{name}")

      assert flash["error"] == "No application is named #{name}."
    end

    assert_raise Plug.BadRequestError, fn -> live(conn, ~p"/applications/#{"off\0ice"}") end
  end

  describe "an application administrator bound in one environment" do
    @describetag evidence: "D-31"

    setup %{environment: staging, version: version} do
      production = environment_fixture(%{name: "production"})
      staging_admin = person_fixture()

      bind_role(
        staging_admin,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

      %{staging_admin: staging_admin, production: production}
    end

    test "sees that environment only", %{
      staging_admin: staging_admin,
      environment: staging,
      production: production
    } do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/office/access")

      assert has_element?(view, "#environments-#{staging.id}")
      refute has_element?(view, "#environments-#{production.id}")
    end

    test "is refused another application's page", %{staging_admin: staging_admin, conn: conn} do
      _payroll =
        submit_manifest!(administrator_of(conn), rename_manifest(manifest_fixture(), "payroll4"))

      assert {:error, {:redirect, %{to: "/"}}} =
               build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/payroll4")
    end
  end

  defp administrator_of(_conn) do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    administrator
  end
end

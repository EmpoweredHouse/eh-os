defmodule EhosWeb.ServiceAgreementLiveTest do
  # D-175: the environment tab of a utility service lists the applications that ask to call it,
  # with "Agree" and "Withdraw" for whoever may deploy it there; the tab of the calling application
  # shows the services it asks for and whether it may call them.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-175"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()

    mock_apply_application_ok()
    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn _spec -> :ok end)

    service = "invoice-pdf-#{System.unique_integer([:positive])}"
    caller = "office-#{System.unique_integer([:positive])}"

    {:ok, _} =
      Deployments.deploy(
        admin,
        target,
        @image,
        Jason.encode!(%{
          "schema" => "ehos.manifest/v9",
          "ehos_yaml" => "ehos.yaml/v8",
          "kind" => "service",
          "application" => service,
          "serves" => [%{"name" => "http", "port" => 8080}],
          "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
        })
      )

    asking =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(caller)
      |> Map.merge(%{
        "schema" => "ehos.manifest/v9",
        "ehos_yaml" => "ehos.yaml/v8",
        "needs" => %{"services" => [%{"name" => service}]}
      })
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(admin, target, @image, asking)

    %{
      conn: log_in_person(conn, administrator),
      target: target,
      service: service,
      caller: caller
    }
  end

  test "a person who may deploy the service agrees on its tab, and withdraws", c do
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.service}?#{[environment: c.target.name]}")

    assert has_element?(view, "#service-caller-#{c.caller}", "asks, not agreed")

    view |> element("#agree-caller-#{c.caller}") |> render_click()

    assert render(view) =~ "You agreed. #{c.caller} can call #{c.service}"
    assert has_element?(view, "#service-caller-#{c.caller}", "agreed")
    assert has_element?(view, "#withdraw-caller-#{c.caller}")

    view |> element("#withdraw-caller-#{c.caller}") |> render_click()

    assert render(view) =~ "You withdrew the service agreement."
    assert has_element?(view, "#agree-caller-#{c.caller}")
  end

  test "the service's tab says why it lists no callers in an environment where none asks", c do
    other = environment_fixture()

    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.service}?#{[environment: other.name]}")

    assert has_element?(view, "#service-callers-empty #no-service-callers", "No callers")
    refute has_element?(view, "#service-callers-list")
  end

  test "the calling application's tab shows the service, its state and the variable", c do
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.caller}?#{[environment: c.target.name]}")

    variable = "EHOS_SERVICE_" <> String.replace(String.upcase(c.service), "-", "_") <> "_URL"

    assert has_element?(view, "#service-called-#{c.service}", "asks, not agreed")
    assert has_element?(view, "#service-called-#{c.service}", variable)
    refute has_element?(view, "#service-callers")
  end

  test "a person who may not deploy the service sees no button", c do
    reader = person_fixture()

    bind_role(
      reader,
      "ehos.registrar",
      {:application, Ehos.Applications.get_application_by_name(c.service).id}
    )

    conn = log_in_person(build_conn(), reader)

    {:ok, view, _html} =
      live(conn, ~p"/applications/#{c.service}?#{[environment: c.target.name]}")

    assert has_element?(view, "#service-caller-#{c.caller}")
    refute has_element?(view, "#agree-caller-#{c.caller}")
  end
end

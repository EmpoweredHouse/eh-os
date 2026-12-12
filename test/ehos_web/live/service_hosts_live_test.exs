defmodule EhosWeb.ServiceHostsLiveTest do
  # D-175 (#1619): the console shows a utility service's hosts outside on both sides' tabs, and the
  # application's side agrees and withdraws on the application's tab and on Approvals, the page of
  # a process owner, who holds ehos.release.approve and nothing else.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Services.Agreements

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

    service_name = "invoice-pdf-#{System.unique_integer([:positive])}"
    caller_name = "office-#{System.unique_integer([:positive])}"

    {:ok, _} =
      Deployments.deploy(
        admin,
        target,
        @image,
        service_manifest(service_name, [%{"host" => "api.office.example.org", "port" => 443}])
      )

    asking =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(caller_name)
      |> Map.merge(%{
        "schema" => "ehos.manifest/v9",
        "ehos_yaml" => "ehos.yaml/v8",
        "needs" => %{"services" => [%{"name" => service_name}]}
      })
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(admin, target, @image, asking)
    service = Applications.get_application_by_name(service_name)
    caller = Applications.get_application_by_name(caller_name)
    {:ok, _} = Agreements.agree(admin, service.id, caller.id, target.id)

    %{
      conn: log_in_person(conn, administrator),
      admin: admin,
      target: target,
      service: service,
      caller: caller
    }
  end

  defp service_manifest(name, egress) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => %{"egress" => egress}
    })
  end

  test "the service's tab shows its hosts and that the application's side waits", c do
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.service.name}?#{[environment: c.target.name]}")

    assert has_element?(view, "#service-hosts", "api.office.example.org:443")
    assert has_element?(view, "#service-caller-#{c.caller.name}", "waits for the application")
  end

  test "the application's tab shows the hosts, and its side agrees and withdraws there", c do
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.caller.name}?#{[environment: c.target.name]}")

    assert has_element?(view, "#services-called-hosts")
    assert has_element?(view, "#service-called-#{c.service.name}", "api.office.example.org:443")

    view |> element("#agree-side-#{c.service.name}") |> render_click()
    assert render(view) =~ "You agreed for #{c.caller.name} to the hosts of #{c.service.name}"
    assert has_element?(view, "#withdraw-side-#{c.service.name}")

    view |> element("#withdraw-side-#{c.service.name}") |> render_click()
    assert render(view) =~ "You withdrew the agreement of #{c.caller.name}"
    assert has_element?(view, "#agree-side-#{c.service.name}")
  end

  test "a page shown before the hosts changed agrees to nothing", c do
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/#{c.caller.name}?#{[environment: c.target.name]}")

    more = [
      %{"host" => "api.office.example.org", "port" => 443},
      %{"host" => "files.office.example.org", "port" => 443}
    ]

    {:ok, _} =
      Deployments.deploy(c.admin, c.target, @image, service_manifest(c.service.name, more))

    # The page refreshes when the deployment lands; a page that had not yet sends the hosts it
    # showed before.
    render_click(view, "agree_side", %{
      "service" => c.service.name,
      "hosts" => "api.office.example.org:443"
    })

    assert render(view) =~ "are not the ones you were shown"

    assert {:ok, [%{application_side: :waiting}]} =
             Agreements.requests(c.admin, c.caller, c.target)
  end

  test "a process owner of the application agrees on Approvals", c do
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, c.caller.id})
    conn = log_in_person(build_conn(), owner)
    row = "#{c.target.name}-#{c.caller.name}-#{c.service.name}"

    {:ok, view, _html} = live(conn, ~p"/promotions")

    assert has_element?(view, "#service-side-#{row}", "api.office.example.org:443")
    view |> element("#agree-side-#{row}") |> render_click()

    assert render(view) =~ "You agreed for #{c.caller.name} to the hosts of #{c.service.name}"
    assert has_element?(view, "#withdraw-side-#{row}")

    assert [%{application_side: :agreed}] = Agreements.for_approver(Scope.for_person(owner))
  end

  test "Approvals lists nothing of the kind to a process owner of another application", c do
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, c.service.id})

    {:ok, view, _html} = live(log_in_person(build_conn(), owner), ~p"/promotions")
    refute has_element?(view, "#service-sides")
  end
end

defmodule EhosWeb.ApplicationFrameLiveTest do
  # D-223: each page of an application is in the frame of its object, with one row of tabs, and
  # each list is a table card; one environment is a page of its own, with a switcher to the
  # others. The ids are those docs/console-map.md names.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks
  import Ehos.LogStore

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Environments.ClusterMock

  @moduletag evidence: "D-223"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  @ready %{
    type: "ephemeral",
    ready: true,
    reason: "Realised",
    message: "In place.",
    clamped: nil,
    deleting: false,
    delivery: [],
    parked: %{
      count: 0,
      counts: nil,
      full: false,
      unseen: 0,
      messages: [],
      lost: [],
      requested: []
    }
  }

  @taking %{
    consumer: "ledger_sinvoices",
    application: "ledger",
    event: "billing.invoice_issued.v1",
    engine_consumer: "ledger.books:inbox:invoices",
    waiting: 3,
    unacknowledged: 1,
    redelivered: 7,
    since: ~U[2026-12-04 10:00:00Z],
    missed_at: nil,
    problems: []
  }

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    other = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, in_force} = Deployments.deploy(admin, target, @image, File.read!(@v2))

    %{
      conn: log_in_person(conn, administrator),
      target: target,
      other: other,
      in_force: in_force
    }
  end

  defp active(view, tab), do: has_element?(view, "#object-tab-#{tab}[aria-current='page']")

  describe "the application's own page" do
    test "opens on its overview, in the frame of the application", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger")

      assert has_element?(view, "#object-header h1", "ledger")
      assert has_element?(view, "#object-path a[href='/applications']", "Applications")
      assert active(view, "overview")

      for tab <- ~w(builds releases environments previews access domains secrets logs settings),
          do: assert(has_element?(view, "#object-tab-#{tab}"))

      # The places of the environments, the first 5, each a link to its page.
      assert has_element?(
               view,
               "#where-it-runs a[href='/applications/ledger?environment=#{c.target.name}']"
             )

      assert has_element?(view, "#where-it-runs-#{c.target.name}-runs", "sha256:aaaaaaaaaaaa")
      assert has_element?(view, "#where-it-runs-#{c.other.name}-runs", "Nothing deployed")
      assert has_element?(view, "#latest-builds-empty")
      refute has_element?(view, "#application-tabs")
    end

    test "shows every environment on its tab Environments", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger?tab=environments")

      assert active(view, "environments")
      assert has_element?(view, "#application-environments-#{c.target.name}")
      assert has_element?(view, "#application-environments-#{c.other.name}")
      refute has_element?(view, "#where-it-runs")
    end

    test "shows the builds on its tab Builds, with a deployment by hand in the foot",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger?tab=builds")

      assert active(view, "builds")
      assert has_element?(view, "#builds-empty")
      assert has_element?(view, "#builds-foot a[href='/deploy?application=ledger']")
    end

    test "shows the roles and their versions on its tab Access", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger?tab=roles")

      assert active(view, "access")
      assert has_element?(view, "#roles-in-force #environments-#{c.target.id}")
      assert has_element?(view, "#all-versions")
      assert has_element?(view, "#access-role-bindings[href='/bindings']")
    end

    test "shows the secrets of one environment on its tab Secrets", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger?tab=secrets")

      assert active(view, "secrets")
      assert has_element?(view, "#secrets")

      assert has_element?(
               view,
               "#secrets-environment-#{c.target.name}[href='/applications/ledger?tab=secrets&environment=#{c.target.name}']"
             )

      refute has_element?(view, "#in-force")
    end

    test "shows what environment templates give previews on its tab Previews", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger?tab=template-defaults")

      assert active(view, "previews")
      assert has_element?(view, "#template-defaults")
    end
  end

  describe "the page of one environment" do
    test "has the switcher to the other environments, and the queue of the application",
         %{conn: conn} = c do
      stub(ClusterMock, :environment_status, fn _name ->
        {:ok, %{@ready | delivery: [@taking, %{@taking | application: "payroll"}]}}
      end)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger?environment=#{c.target.name}")
      render_async(view)

      assert active(view, "environments")
      assert has_element?(view, "#object-switcher summary", c.target.name)

      assert has_element?(
               view,
               "#object-switcher-#{c.other.name}[href='/applications/ledger?environment=#{c.other.name}']"
             )

      assert has_element?(
               view,
               "#object-switcher-all[href='/applications/ledger?tab=environments']"
             )

      assert has_element?(view, "#object-path a[href='/applications/ledger']", "ledger")
      assert has_element?(view, "#in-force-image", @image)

      # Only the application's own events, never another's in the same environment.
      assert has_element?(view, "#environment-delivery", "billing.invoice_issued.v1")
      refute has_element?(view, "#environment-delivery", "payroll")
      refute has_element?(view, "#secrets")
    end
  end

  describe "the application's other pages" do
    test "Releases, Logs and Settings are its tabs", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#object-header h1", "ledger")
      assert active(view, "releases")
      assert has_element?(view, "#promotions")

      stub_log_store([])
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/logs?environment=#{c.target.name}")
      assert active(view, "logs")

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/deployment-trusts")
      assert active(view, "settings")
      assert has_element?(view, "#trusts")
    end

    test "the contracts of a deployment are under the tab Environments", %{conn: conn} = c do
      {:ok, view, _html} =
        live(conn, ~p"/applications/ledger/deployments/#{c.in_force.id}/graph")

      assert has_element?(view, "#object-header")
      assert active(view, "environments")
      assert has_element?(view, "#graph-deployment")
    end

    test "deploying a build of an application is under its tab Builds", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/deploy?application=ledger")

      assert has_element?(view, "#object-header h1", "ledger")
      assert active(view, "builds")
    end
  end

  describe "the menu" do
    test "no longer links Deploy, Landscape and Role bindings", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger")

      for id <- ~w(nav-deploy nav-landscape nav-bindings),
          do: refute(has_element?(view, "##{id}"))
    end
  end
end

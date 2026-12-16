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
  alias Ehos.Applications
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

      for tab <- ~w(promotions environments previews access domains secrets logs settings),
          do: assert(has_element?(view, "#object-tab-#{tab}"))

      # A summary: what runs in production, and each ephemeral environment in one line that links
      # its page; the lists themselves are on the tabs Promotions and Environments.
      assert has_element?(view, "#application-kind", "what runs in production")
      assert has_element?(view, "#in-production-empty")

      assert has_element?(
               view,
               "#in-production-promotions[href='/applications/ledger/promotions']"
             )

      assert has_element?(
               view,
               "#ephemeral-#{c.target.name} a[href='/applications/ledger/environments/#{c.target.name}']"
             )

      assert has_element?(view, "#ephemeral-#{c.target.name}", "sha256:aaaaaaaaaaaa")
      assert has_element?(view, "#ephemeral-#{c.other.name}", "runs nothing")
      assert has_element?(view, "#ephemeral-all[href='/applications/ledger/environments']")
      refute has_element?(view, "#where-it-runs")
      refute has_element?(view, "#latest-builds")
      refute has_element?(view, "#application-tabs")
    end

    test "shows every environment on its tab Environments", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments")

      assert active(view, "environments")
      assert has_element?(view, "#application-environments-#{c.target.name}")
      assert has_element?(view, "#application-environments-#{c.other.name}")
      assert has_element?(view, "#application-kind", "lists the environments you can see")
      refute has_element?(view, "#ephemeral")
    end

    test "shows the versions on its tab Promotions, with a deployment by hand in the foot",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions")

      assert active(view, "promotions")
      assert has_element?(view, "#builds-empty")
      assert has_element?(view, "#builds-foot a[href='/applications/ledger/promotions/deploy']")
    end

    test "shows the roles and their versions on its tab Access", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/access")

      assert active(view, "access")
      assert has_element?(view, "#roles-in-force #environments-#{c.target.id}")
      assert has_element?(view, "#all-versions")
      assert has_element?(view, "#access-role-bindings[href='/bindings']")
    end

    test "shows the secrets of one environment on its tab Secrets", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/secrets")

      assert active(view, "secrets")
      assert has_element?(view, "#secrets")

      assert has_element?(
               view,
               "#secrets-environment-#{c.target.name}[href='/applications/ledger/secrets?environment=#{c.target.name}']"
             )

      refute has_element?(view, "#in-force")
    end

    test "shows what environment templates give previews on its tab Previews", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/previews")

      assert active(view, "previews")
      assert has_element?(view, "#previews-head #no-templates")
    end
  end

  describe "the page of one environment" do
    # D-239: the application's header stays; the environment's line is under the tabs.
    test "keeps the application's header, and has the switcher to the other environments under the tabs",
         %{conn: conn} = c do
      stub(ClusterMock, :environment_status, fn _name ->
        {:ok, %{@ready | delivery: [@taking, %{@taking | application: "payroll"}]}}
      end)

      {:ok, list, _html} = live(conn, ~p"/applications/ledger/environments")
      header = list |> element("#object-header") |> render()

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{c.target.name}")
      render_async(view)

      assert view |> element("#object-header") |> render() == header
      assert has_element?(view, "#object-header h1", "ledger")
      assert active(view, "environments")
      assert has_element?(view, "#level-back[href='/applications/ledger/environments']")
      assert has_element?(view, "#level-header h2 #level-switcher summary", c.target.name)
      assert page_title(view) =~ "#{c.target.name} · ledger"

      assert has_element?(
               view,
               "#level-switcher-#{c.other.name}[href='/applications/ledger/environments/#{c.other.name}']"
             )

      assert has_element?(
               view,
               "#level-switcher-all[href='/applications/ledger/environments']"
             )

      assert has_element?(view, "#level-header #environment-landscape")
      assert has_element?(view, "#in-force-image", @image)

      # Only the application's own events, never another's in the same environment.
      assert has_element?(view, "#environment-delivery", "billing.invoice_issued.v1")
      refute has_element?(view, "#environment-delivery", "payroll")
      refute has_element?(view, "#secrets")
    end
  end

  describe "what a reader sees who may not see all of it" do
    test "someone bound in one environment sees only that environment's place", c do
      ledger = Applications.get_application_by_name("ledger")
      bound = person_fixture()
      bind_role(bound, "ehos.application_administrator", {:application, ledger.id, c.target.id})
      conn = log_in_person(c.conn, bound)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger")
      assert has_element?(view, "#ephemeral-#{c.target.name}")
      refute has_element?(view, "#ephemeral-#{c.other.name}")

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments")
      assert has_element?(view, "#application-environments-#{c.target.name}")
      refute has_element?(view, "#application-environments-#{c.other.name}")

      # What they may do in that environment, they reach from the application's tabs.
      assert has_element?(view, "#object-tab-promotions")
      assert has_element?(view, "#object-tab-access")

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions/deploy")
      assert has_element?(view, "#object-header h1", "ledger")
    end

    test "rights held in another application give no link on this one's tabs", c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")

      manifest =
        File.read!(@v2) |> Jason.decode!() |> rename_manifest_v2("payroll") |> Jason.encode!()

      {:ok, _} = Deployments.deploy(Scope.for_person(administrator), c.target, @image, manifest)
      ledger = Applications.get_application_by_name("ledger")
      payroll = Applications.get_application_by_name("payroll")
      reader = person_fixture()
      bind_role(reader, "ehos.registrar", {:application, ledger.id})
      bind_role(reader, "ehos.application_administrator", {:application, payroll.id})

      conn = log_in_person(c.conn, reader)
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/access")
      assert has_element?(view, "#object-tab-access")
      refute has_element?(view, "#access-role-bindings")

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions")
      refute has_element?(view, "#deploy-by-hand")
    end

    test "a deployer of another application gets no frame of this one where they deploy",
         %{conn: conn} = c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")

      manifest =
        File.read!(@v2) |> Jason.decode!() |> rename_manifest_v2("payroll") |> Jason.encode!()

      {:ok, _} = Deployments.deploy(Scope.for_person(administrator), c.target, @image, manifest)
      payroll = Applications.get_application_by_name("payroll")
      deployer = person_fixture()
      bind_role(deployer, "ehos.application_administrator", {:application, payroll.id})
      conn = log_in_person(conn, deployer)

      {:ok, view, _html} = live(conn, ~p"/applications/payroll/promotions/deploy")
      assert has_element?(view, "#object-header h1", "payroll")

      # The page says nothing of whether an application of the other name exists.
      for name <- ["ledger", "nothing-of-that-name"] do
        {:ok, view, _html} = live(conn, ~p"/applications/#{name}/promotions/deploy")
        refute has_element?(view, "#object-header")
      end
    end

    test "the parked messages of the page are the application's own, and asked for there",
         %{conn: conn} = c do
      message = %{
        sequence: 3,
        consumer: "ledger_sinvoices",
        application: "ledger",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger.books:inbox:invoices",
        id: "event-5",
        published_at: nil,
        parked_at: ~U[2026-12-04 10:00:00Z],
        deliveries: 10,
        reason: nil
      }

      hidden = %{message | sequence: 4, consumer: "payroll_s", application: "payroll"}
      parked = %{@ready.parked | count: 2, messages: [message, hidden]}

      stub(ClusterMock, :environment_status, fn _ ->
        {:ok, %{@ready | parked: parked, delivery: [@taking]}}
      end)

      test = self()

      expect(ClusterMock, :request_parked, fn _environment, [request] ->
        send(test, {:requested, request})
        {:ok, [request.id]}
      end)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{c.target.name}")
      render_async(view)

      assert has_element?(view, "#environment-parked-3", "event-5")
      refute has_element?(view, "#environment-parked-4")

      view |> element("#environment-parked-3-deliver") |> render_click()

      assert_received {:requested, %{action: :deliver, consumer: "ledger_sinvoices", sequence: 3}}
      assert render(view) =~ "EHOS recorded your request to deliver the message again."
    end
  end

  describe "what the page reads again" do
    test "the ephemeral environments show what runs once a deployment of it moves",
         %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger")
      assert has_element?(view, "#ephemeral-#{c.target.name}", "activating")

      {:ok, active} = c.in_force |> Ecto.Changeset.change(state: :active) |> Ehos.Repo.update()
      send(view.pid, {Deployments, :moved, active})

      assert has_element?(view, "#ephemeral-#{c.target.name}", "active")
      refute has_element?(view, "#ephemeral-#{c.target.name}", "activating")
    end

    test "the Access tab says it has nothing to show once its right is gone", c do
      ledger = Applications.get_application_by_name("ledger")
      registrar = person_fixture()
      binding = bind_role(registrar, "ehos.application_administrator", {:application, ledger.id})

      {:ok, view, _html} =
        live(log_in_person(c.conn, registrar), ~p"/applications/ledger/access")

      assert has_element?(view, "#environments #environments-#{c.target.id}")
      refute has_element?(view, "#no-environments")

      Ehos.Repo.delete!(binding)
      send(view.pid, {Deployments, :moved, c.in_force})

      assert has_element?(view, "#no-environments")
    end

    test "an environment's page reads the cluster again only once the read before answered",
         %{conn: conn} = c do
      test = self()

      # Each read waits until the test lets it answer.
      stub(ClusterMock, :environment_status, fn name ->
        send(test, {:reading, name, self()})

        receive do
          :go -> {:ok, @ready}
        end
      end)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{c.target.name}")
      target = c.target.name
      assert_receive {:reading, ^target, first}

      # The tab's state, told at mount, starts no read while the first runs.
      render_hook(view, "shown", %{"hidden" => false})
      refute_receive {:reading, _name, _pid}, 100

      # Refused requests and a tick during the read start no read of their own.
      for _request <- 1..3, do: render_hook(view, "parked", %{"action" => "neither"})
      send(view.pid, :refresh)
      _html = render(view)
      refute_receive {:reading, _name, _pid}, 100

      # A read of another environment stops the one before, so one runs at a time.
      watched = Process.monitor(first)
      render_patch(view, ~p"/applications/ledger/environments/#{c.other.name}")
      other = c.other.name
      assert_receive {:reading, ^other, second}
      assert_receive {:DOWN, ^watched, :process, ^first, {:shutdown, :cancel}}
      send(second, :go)
      render_async(view)
    end

    test "an environment's page reads nothing while its tab is hidden", %{conn: conn} = c do
      test = self()

      stub(ClusterMock, :environment_status, fn name ->
        send(test, {:reading, name})
        {:ok, @ready}
      end)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{c.target.name}")
      target = c.target.name
      assert_receive {:reading, ^target}
      render_async(view)

      render_hook(view, "shown", %{"hidden" => true})
      send(view.pid, :refresh)
      _html = render(view)
      refute_receive {:reading, _name}, 100

      render_hook(view, "shown", %{"hidden" => false})
      assert_receive {:reading, ^target}
      render_async(view)
    end

    test "an environment's page never shows the queue read for another", %{conn: conn} = c do
      test = self()

      # Each read waits until the test lets it answer, so the test decides when each lands.
      stub(ClusterMock, :environment_status, fn name ->
        send(test, {:reading, name, self()})

        receive do
          :go when name == c.target.name -> {:ok, %{@ready | delivery: [@taking]}}
          :go -> {:ok, @ready}
        end
      end)

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{c.target.name}")
      target = c.target.name
      assert_receive {:reading, ^target, first}
      send(first, :go)
      render_async(view)
      assert has_element?(view, "#environment-delivery")

      # Another environment's page starts from no queue, until its own read answers.
      render_patch(view, ~p"/applications/ledger/environments/#{c.other.name}")
      other = c.other.name
      assert_receive {:reading, ^other, second}
      refute has_element?(view, "#environment-delivery")
      send(second, :go)
    end
  end

  describe "the application's other pages" do
    test "Promotions, Logs and Settings are its tabs", %{conn: conn} = c do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#object-header h1", "ledger")
      assert active(view, "promotions")
      assert has_element?(view, "#promotions")

      stub_log_store([])
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/logs?environment=#{c.target.name}")
      assert active(view, "logs")

      {:ok, view, _html} = live(conn, ~p"/applications/ledger/settings")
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

    test "deploying a build of an application is under its tab Promotions", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions/deploy")

      assert has_element?(view, "#object-header h1", "ledger")
      assert active(view, "promotions")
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

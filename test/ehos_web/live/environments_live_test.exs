defmodule EhosWeb.EnvironmentsLiveTest do
  # D-55, D-57 and D-58 in the console: the environments with what the operator reported, the form
  # that creates one, and removing one.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import ExUnit.CaptureLog
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Environments.ClusterMock
  alias Ehos.Environments.Templates

  @moduletag evidence: "D-55"

  setup :verify_on_exit!

  @ready %{
    type: "production",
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

  setup %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{conn: log_in_person(conn, operator), operator: operator}
  end

  describe "/installation/environments" do
    test "lists every environment with its type and what the operator reported", %{conn: conn} do
      ready = environment_fixture(%{name: "production-eu", type: "production"})
      failing = environment_fixture(%{name: "review-3"})
      absent = environment_fixture(%{name: "review-4"})

      mock_environment_statuses(
        {:ok,
         %{
           "production-eu" => @ready,
           "review-3" => %{
             type: "ephemeral",
             ready: false,
             reason: "NotApplied",
             message: "no",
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
         }}
      )

      {:ok, view, _html} = live(conn, ~p"/installation/environments")
      render_async(view)

      assert has_element?(
               view,
               "#environments a[href='/installation/environments/production-eu']"
             )

      assert has_element?(view, "#environments-#{ready.id}-state", "ready")
      assert has_element?(view, "#environments-#{failing.id}-state", "not ready")
      assert has_element?(view, "#environments-#{absent.id}-state", "not in the cluster")
      refute has_element?(view, "#cluster-unknown")
    end

    # D-133: an environment of no application is removed on its own page, never from the list.
    test "a removal sent for an environment of no application leads to its own page", %{
      conn: conn
    } do
      environment_fixture(%{name: "review-5"})
      mock_environment_statuses({:ok, %{}})
      {:ok, view, _html} = live(conn, ~p"/installation/environments")

      render_submit(view, "remove_environment", %{
        "name" => "review-5",
        "remove" => %{"confirm" => "review"}
      })

      assert has_element?(view, "#flash-error", "Remove review-5 on its own page")
      assert Environments.get_environment_by_name("review-5")
    end

    test "renders without waiting for the cluster, which it asks once connected", %{conn: conn} do
      environment = environment_fixture()

      # The first render, before the socket connects, asks the cluster nothing.
      document =
        conn
        |> get(~p"/installation/environments")
        |> html_response(200)
        |> LazyHTML.from_document()

      assert document
             |> LazyHTML.query("#environments-#{environment.id}-state")
             |> LazyHTML.text() =~ "checking"
    end

    test "says so when the cluster cannot be asked", %{conn: conn} do
      environment = environment_fixture()
      mock_environment_statuses({:error, :timeout})

      {:ok, view, _html} = live(conn, ~p"/installation/environments")
      render_async(view)

      assert has_element?(view, "#cluster-unknown")
      assert has_element?(view, "#environments-#{environment.id}-state", "unknown")
    end

    test "reads the operator's reports again while it is open", %{conn: conn} do
      environment = environment_fixture()
      mock_environment_statuses({:ok, %{}})
      {:ok, view, _html} = live(conn, ~p"/installation/environments")
      render_async(view)
      assert has_element?(view, "#environments-#{environment.id}-state", "not in the cluster")

      mock_environment_statuses({:ok, %{environment.name => @ready}})
      send(view.pid, :refresh)
      render_async(view)

      assert has_element?(view, "#environments-#{environment.id}-state", "ready")
    end

    @tag evidence: "D-57"
    test "creates an environment, a second production one included", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      mock_environment_status_not_found()
      mock_apply_environment_ok()

      {:ok, view, _html} = live(conn, ~p"/installation/environments")

      # The list opens the form in the head of its card, and closes it once it creates.
      for name <- ["production-eu", "production-us"] do
        view |> element("#new-environment") |> render_click()
        assert has_element?(view, "#environments #environment-form")

        view
        |> form("#environment-form", environment: %{name: name, type: "production"})
        |> render_submit()

        assert_patch(view, ~p"/installation/environments")

        assert Environments.get_environment_by_name(name).type == :production
      end

      assert has_element?(
               view,
               "#environments a[href='/installation/environments/production-us']"
             )

      assert has_element?(view, "#flash-info", "The operator now makes its namespace.")
    end

    # The list is not rendered while the form is open, so what was streamed to it then is gone.
    test "lists the environments again when the form is left without creating", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      environment = environment_fixture(%{name: "production-eu", type: "production"})

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")
      render_async(view)
      assert has_element?(view, "#environment-form")

      view |> element("#back-to-environments") |> render_click()

      assert_patch(view, ~p"/installation/environments")
      assert has_element?(view, "#environments-#{environment.id}-state")
    end

    test "opens the form afresh after it was left", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      view
      |> form("#environment-form", environment: %{name: "Prod", type: "production"})
      |> render_change()

      assert has_element?(view, "#environment-form", "must be lowercase letters")

      view |> element("#back-to-environments") |> render_click()
      view |> element("#new-environment") |> render_click()

      refute has_element?(view, "#environment-form", "must be lowercase letters")
      refute has_element?(view, "#environment-form input[value=Prod]")
    end

    # One refresh loop per page: creating does not start another beside it.
    test "shows a new environment as being checked, and asks the cluster no more often", %{
      conn: conn
    } do
      # Once, when the page connects; the refresh after it is five seconds away.
      mock_environment_statuses_once()
      mock_environment_status_not_found()
      mock_apply_environment_ok()

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")
      render_async(view)

      view
      |> form("#environment-form", environment: %{name: "review-11", type: "production"})
      |> render_submit()

      render_async(view)

      environment = Environments.get_environment_by_name("review-11")
      assert has_element?(view, "#environments-#{environment.id}-state", "checking")
    end

    test "shows what is wrong with a name before anything is created", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      view
      |> form("#environment-form", environment: %{name: "Prod", type: "production"})
      |> render_change()

      assert has_element?(view, "#environment-form", "must be lowercase letters")

      view
      |> form("#environment-form",
        environment: %{name: String.duplicate("a", 55), type: "production"}
      )
      |> render_submit()

      assert has_element?(view, "#environment-form", "should be at most 54 character(s)")
      assert Environments.list_environments() == []
    end

    test "says the cluster refused, and creates nothing", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      mock_environment_status({:error, :timeout})

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      view
      |> form("#environment-form", environment: %{name: "uat", type: "production"})
      |> render_submit()

      assert has_element?(view, "#flash-error", "EHOS changed nothing.")
      assert Environments.get_environment_by_name("uat") == nil
    end

    # D-63: 57 less `ehos_`, 40 characters and `_` leaves 11.
    test "says how long a name may be beside an application with a database", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})

      application =
        Ehos.Repo.insert!(%Ehos.Applications.Application{name: String.duplicate("b", 40)})

      Ehos.Repo.insert!(%Ehos.Resources.Binding{
        environment_id: environment_fixture(%{type: "production", name: "p"}).id,
        kind: "postgres",
        resource_id: resource_fixture().id,
        application_id: application.id,
        schema: "ehos_#{application.name}_p"
      })

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")

      view
      |> form("#environment-form",
        environment: %{name: String.duplicate("e", 12), type: "production"}
      )
      |> render_submit()

      assert has_element?(view, "#flash-error", "a name of at most 11 characters.")
      assert has_element?(view, "#flash-error", "ehos_#{application.name}_eeeeeeeeeeee would be")

      # A binding gone between the refusal and the message leaves nothing to name.
      assert EhosWeb.EnvironmentsLive.refusal({:schema_too_long, []}) =~
               "too long. Give the environment a name of at most"

      assert Environments.get_environment_by_name(String.duplicate("e", 12)) == nil
    end

    # #699: what is offered is read each time the list or the form is shown, the types and the
    # applications together; a creation refused once the right is gone leaves the form.
    test "offers the form by the rights held when it is shown, not when the list opened", %{
      conn: conn
    } do
      mock_environment_statuses({:ok, %{}})
      environment = environment_fixture(%{type: "production"})
      version = submit_manifest!(admin())
      person = person_fixture()

      bind_role(
        person,
        "ehos.application_administrator",
        {:application, version.application_id, environment.id}
      )

      {:ok, view, _html} = live(log_in_person(conn, person), ~p"/installation/environments")
      refute has_element?(view, "#new-environment")

      binding =
        bind_role(
          person,
          "ehos.application_administrator",
          {:application, version.application_id}
        )

      render_patch(view, ~p"/installation/environments")
      view |> element("#new-environment") |> render_click()
      assert has_element?(view, "#environment-form option[value=ephemeral]")
      assert has_element?(view, "#environment-form option[value=office]")

      Ehos.Repo.delete!(binding)

      view
      |> form("#environment-form",
        environment: %{name: "office-try", type: "ephemeral", application: "office"}
      )
      |> render_submit()

      assert_patch(view, ~p"/installation/environments")
      assert has_element?(view, "#flash-error", "ehos.application.deploy")
      refute has_element?(view, "#environment-form")
      refute has_element?(view, "#new-environment")
      assert Environments.get_environment_by_name("office-try") == nil

      # The form's address, shown again, is the list's.
      render_patch(view, ~p"/installation/environments?new")
      assert_patch(view, ~p"/installation/environments")
      refute has_element?(view, "#environment-form")
    end

    # D-161, rule 8: the box, ticked at first, makes it without the template's role bindings and
    # people agreement when it is cleared.
    test "makes an ephemeral environment without the template's entries when the box is cleared",
         %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      mock_environment_status_not_found()
      mock_apply_environment_ok()
      admin = admin()
      submit_manifest!(admin)
      template = "previews-#{System.unique_integer([:positive])}"

      {:ok, _template} =
        Templates.create(Scope.for_person(admin), %{"name" => template})

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")
      render_change(view, "validate", %{"environment" => %{"type" => "ephemeral"}})
      assert has_element?(view, "#environment-template-entries[checked]")

      view
      |> form("#environment-form",
        environment: %{
          name: "office-bare",
          type: "ephemeral",
          application: "office",
          template: template,
          template_entries: "false"
        }
      )
      |> render_submit()

      assert Environments.get_environment_by_name("office-bare").template_entries == false

      {:ok, view, _html} = live(conn, ~p"/installation/environments?new")
      render_change(view, "validate", %{"environment" => %{"type" => "ephemeral"}})

      view
      |> form("#environment-form",
        environment: %{
          name: "office-full",
          type: "ephemeral",
          application: "office",
          template: template
        }
      )
      |> render_submit()

      assert Environments.get_environment_by_name("office-full").template_entries == true
    end

    # #699: refused one type for a right gone meanwhile, the form opens afresh with the other.
    test "opens the form again with the type still offered once creating one is refused", %{
      conn: conn
    } do
      mock_environment_statuses({:ok, %{}})
      version = submit_manifest!(admin())
      person = person_fixture()
      manage = bind_role(person, "ehos.platform_operator")
      bind_role(person, "ehos.application_administrator", {:application, version.application_id})

      {:ok, view, _html} = live(log_in_person(conn, person), ~p"/installation/environments?new")
      assert has_element?(view, "#environment-form option[value=production]")

      Ehos.Repo.delete!(manage)

      view
      |> form("#environment-form", environment: %{name: "production-x", type: "production"})
      |> render_submit()

      assert_patch(view, ~p"/installation/environments?new")
      assert has_element?(view, "#flash-error", "ehos.environment.manage")
      refute has_element?(view, "#environment-form option[value=production]")
      assert has_element?(view, "#environment-application")
      assert Environments.get_environment_by_name("production-x") == nil
    end

    test "shows no form to someone who may not create environments", %{conn: conn} do
      mock_environment_statuses({:ok, %{}})
      # An application's administrator in one environment only: they see the environments, may
      # make no production one, and no ephemeral one, which belongs to an application (D-98).
      environment = environment_fixture(%{type: "production"})
      version = submit_manifest!(admin())
      person = person_fixture()

      bind_role(
        person,
        "ehos.application_administrator",
        {:application, version.application_id, environment.id}
      )

      {:ok, view, _html} = live(log_in_person(conn, person), ~p"/installation/environments")
      refute has_element?(view, "#new-environment")

      # The form's address takes them to the list's (#688).
      assert {:error, {:live_redirect, %{to: "/installation/environments"}}} =
               live(log_in_person(conn, person), ~p"/installation/environments?new")
    end
  end

  describe "/installation/environments/:name" do
    test "reads the cluster again only once the read before it answered", %{conn: conn} do
      environment = environment_fixture()
      test = self()

      # Each read waits until the test lets it answer.
      stub(ClusterMock, :environment_status, fn _name ->
        send(test, {:reading, self()})

        receive do
          :go -> {:ok, @ready}
        end
      end)

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/#{environment.name}"
        )

      assert_receive {:reading, first}

      # The tab's state, told at mount, starts no read while the first runs.
      render_hook(view, "shown", %{"hidden" => false})
      refute_receive {:reading, _another}, 100

      # Refused requests and a tick during the read start no read of their own.
      for _request <- 1..3, do: render_hook(view, "parked", %{"action" => "neither"})

      send(view.pid, :refresh)
      _html = render(view)
      refute_receive {:reading, _another}, 100

      send(first, :go)
      render_async(view)
      send(view.pid, :refresh)
      assert_receive {:reading, second}
      send(second, :go)
      render_async(view)

      # The end of a read starts no read: the next waits for the timer.
      refute_receive {:reading, _another}, 100
    end

    # #2432: each request reads the cluster, so a person asks a bounded number of them.
    test "says when to ask again after too many requests about parked messages", %{conn: conn} do
      environment = environment_fixture()
      person = platform_viewer_fixture()
      stub(ClusterMock, :environment_status, fn _name -> {:ok, @ready} end)

      Ehos.RateLimits.stub_hits(%{
        "parked_message:#{person.id}:#{environment.id}" => {:deny, 12_400}
      })

      {:ok, view, _html} =
        live(log_in_person(conn, person), ~p"/installation/environments/#{environment.name}")

      render_async(view)

      render_hook(view, "parked", %{"action" => "drop", "consumer" => "ledger8_sinvoices"})

      assert render(view) =~
               "You sent too many requests about parked messages in this environment. " <>
                 "Ask again in 13 seconds."
    end

    test "reads nothing while its tab is hidden, and reads at once when shown", %{conn: conn} do
      environment = environment_fixture()
      test = self()

      stub(ClusterMock, :environment_status, fn _name ->
        send(test, {:reading, self()})
        {:ok, @ready}
      end)

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/#{environment.name}"
        )

      assert_receive {:reading, _first}
      render_async(view)

      render_hook(view, "shown", %{"hidden" => true})
      send(view.pid, :refresh)
      _html = render(view)
      refute_receive {:reading, _another}, 100

      render_hook(view, "shown", %{"hidden" => false})
      assert_receive {:reading, _shown}
      render_async(view)

      # Hidden and shown again before its tick, the page waits for the tick.
      render_hook(view, "shown", %{"hidden" => true})
      render_hook(view, "shown", %{"hidden" => false})
      refute_receive {:reading, _another}, 100
    end

    test "shows the environment, its namespace and what the operator said", %{conn: conn} do
      environment_fixture(%{name: "production", type: "production"})

      mock_environment_status(
        "production",
        {:ok,
         %{
           type: "production",
           ready: false,
           reason: "NamespaceTaken",
           message: "Taken.",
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
         }}
      )

      {:ok, view, _html} = live(conn, ~p"/installation/environments/production")
      render_async(view)

      assert has_element?(view, "#environment-namespace", "ehos-env-production")
      assert has_element?(view, "#environment-state", "not ready")
      assert has_element?(view, "#environment-message", "Taken.")

      # The message can quote the API server: only those who manage environments see it.
      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/production"
        )

      render_async(view)
      assert has_element?(view, "#environment-state", "not ready")
      refute has_element?(view, "#environment-message")
    end

    test "shows an object being removed, and one the cluster has not got", %{conn: conn} do
      environment_fixture(%{name: "review-5"})

      mock_environment_status({:ok, %{@ready | deleting: true, delivery: []}})

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-5")
      render_async(view)
      assert has_element?(view, "#environment-state", "removing")

      mock_environment_status_not_found()
      send(view.pid, :refresh)
      render_async(view)
      assert has_element?(view, "#environment-state", "not in the cluster")

      mock_environment_status({:error, :timeout})
      send(view.pid, :refresh)
      render_async(view)
      assert has_element?(view, "#environment-state", "unknown")
    end

    test "removes it, and goes back to the list", %{conn: conn} do
      environment_fixture(%{name: "review-6"})
      mock_environment_status({:ok, @ready})
      mock_delete_environment_once("review-6")

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-6")
      assert has_element?(view, "#environment-removal-explained", "deletes the namespace")

      # D-100: not without its name.
      view |> form("#remove-environment", remove: %{confirm: "review-7"}) |> render_submit()

      assert has_element?(
               view,
               "#remove_confirm-errors",
               "Type the environment's name to remove it."
             )

      assert has_element?(view, "#remove_confirm[value='review-7']")

      view |> form("#remove-environment", remove: %{confirm: "review-6"}) |> render_submit()

      assert assert_redirect(view, "/installation/environments")["info"] =~
               "You removed the environment review-6"

      assert Environments.get_environment_by_name("review-6") == nil
    end

    # D-133: an ephemeral one is taken down whole, so only one of another type is refused for this.
    test "says why removing it was refused", %{conn: conn} do
      environment = environment_fixture(%{name: "review-9", type: "production"})
      administrator = admin()
      conn = log_in_person(conn, administrator)
      version = submit_manifest!(administrator)

      bind_role(
        person_fixture(),
        "ehos.audit.read",
        {:application, version.application_id, environment.id}
      )

      mock_environment_status({:ok, @ready})

      {:ok, view, _html} = live(conn, ~p"/installation/environments/review-9")

      view |> form("#remove-environment", remove: %{confirm: "review-9"}) |> render_submit()

      assert has_element?(
               view,
               "#flash-error",
               "resource bindings, secrets and mapped domains"
             )

      assert Environments.get_environment_by_name("review-9")
    end

    test "shows no removal to someone who may not remove it", %{conn: conn} do
      environment_fixture(%{name: "review-10"})
      mock_environment_status({:ok, @ready})

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/review-10"
        )

      refute has_element?(view, "#remove-environment")
    end

    # D-53, D-105: what is deployed there, to whom its application's page would show it. An
    # ephemeral environment, since production is reached by promotion.
    test "shows what is deployed there to those who may see it, and to no one else",
         %{conn: conn} do
      environment = environment_fixture()

      default_binding_fixture(
        environment,
        resource_fixture(serves: :non_production)
      )

      mock_environment_status_not_found()

      mock_apply_application_ok()

      mock_apply_deployment_ok()

      image = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

      {:ok, _} =
        Deployments.deploy(
          Scope.for_person(admin()),
          environment,
          image,
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger8")
          |> Jason.encode!()
        )

      {:ok, view, _html} = live(conn, ~p"/installation/environments/#{environment.name}")
      assert has_element?(view, "#deployed-ledger8", image)

      assert has_element?(
               view,
               "#deployed-ledger8 a[href='/applications/ledger8/environments/#{environment.name}']"
             )

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/#{environment.name}"
        )

      refute has_element?(view, "#deployed-ledger8")
      assert has_element?(view, "#environment-deployments-empty #nothing-deployed")
      assert has_element?(view, "#environment-deployments-explained", "deployment in force")
    end

    # #2107: how each application there takes its events, as the operator read it.
    test "shows how the applications it may see there take their events", %{conn: conn} do
      environment = environment_fixture()
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      {:ok, _} =
        Deployments.deploy(
          Scope.for_person(admin()),
          environment,
          "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger8")
          |> Jason.encode!()
        )

      taking = %{
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        waiting: 3,
        unacknowledged: 1,
        redelivered: 7,
        since: ~U[2026-12-04 10:00:00Z],
        missed_at: nil,
        problems: [:missed, :stuck]
      }

      # An application the reader may not see there.
      hidden = %{taking | application: "payroll", problems: []}

      blocked = %{
        taking
        | engine_consumer: "ledger8.audit:inbox:invoices",
          missed_at: ~U[2026-12-04 09:00:00Z],
          problems: [:missed, :blocked, :at_risk]
      }

      idle = %{taking | engine_consumer: "ledger8.archive:inbox:invoices", problems: []}

      mock_environment_status({:ok, %{@ready | delivery: [taking, blocked, idle, hidden]}})

      # #2371: the page reads the status in a task; the rows show once it answers.
      {:ok, view, _html} = live(conn, ~p"/installation/environments/#{environment.name}")
      render_async(view)
      row = "#environment-delivery-list [id^='environment-delivery-ledger8-']"

      assert has_element?(view, row, "billing.invoice_issued.v1")
      assert has_element?(view, row, "2026-12-04 10:00 UTC")
      assert has_element?(view, row <> " [title^='The oldest message waits']", "stuck")
      # A miss whose time the status does not say.
      assert has_element?(view, row <> " [title^='The stream dropped a message']", "missed")
      assert has_element?(view, row <> " [title^='By 2026-12-04 09:00 UTC']", "missed")

      assert has_element?(
               view,
               row <> " [title^='The application did not acknowledge']",
               "blocked"
             )

      assert has_element?(view, row <> " [title^='The stream will soon drop']", "at risk")
      assert has_element?(view, row, "taking")
      refute has_element?(view, "[id^='environment-delivery-payroll-']")

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/#{environment.name}"
        )

      render_async(view)

      refute has_element?(view, "#environment-delivery")
    end

    # #2114: a person bound to one application there does not see another deployed beside it,
    # as `.claude/review.md`'s "What a person may see" asks.
    test "shows a person bound to one application there only that one's events", %{conn: conn} do
      environment = environment_fixture()
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      [ledger, _beside] =
        for name <- ["ledger8", "ledger9"] do
          {:ok, deployment} =
            Deployments.deploy(
              Scope.for_person(admin()),
              environment,
              "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
              File.read!("test/support/fixtures/manifests/ledger.v2.json")
              |> Jason.decode!()
              |> rename_manifest_v2(name)
              |> Jason.encode!()
            )

          deployment
        end

      bound = person_fixture()

      bind_role(
        bound,
        "ehos.application_administrator",
        {:application, ledger.application_id, environment.id}
      )

      taking = %{
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        waiting: 0,
        unacknowledged: 0,
        redelivered: 0,
        since: nil,
        missed_at: nil,
        problems: []
      }

      beside = %{
        taking
        | application: "ledger9",
          consumer: "ledger9_sinvoices",
          engine_consumer: "ledger9.books:inbox:invoices"
      }

      parked = %{
        sequence: 3,
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        id: "event-5",
        published_at: nil,
        parked_at: ~U[2026-12-04 10:00:00Z],
        deliveries: 10,
        reason: nil
      }

      parked_beside = %{
        parked
        | sequence: 4,
          consumer: "ledger9_sinvoices",
          application: "ledger9",
          engine_consumer: "ledger9.books:inbox:invoices"
      }

      mock_environment_status(
        {:ok,
         %{
           @ready
           | delivery: [taking, beside],
             parked: %{@ready.parked | count: 2, messages: [parked, parked_beside]}
         }}
      )

      {:ok, view, _html} =
        live(log_in_person(conn, bound), ~p"/installation/environments/#{environment.name}")

      # The operator's report is read in a task once the page is connected.
      render_async(view)

      assert has_element?(
               view,
               "#environment-delivery-list [id^='environment-delivery-ledger8-']"
             )

      refute has_element?(view, "[id^='environment-delivery-ledger9-']")
      assert has_element?(view, "#environment-parked-3")
      refute has_element?(view, "#environment-parked-4")
    end

    # D-216: the messages parked there, which a person who deploys the application handles.
    @tag evidence: "D-216"
    test "shows the messages parked there, and asks the operator to deliver one again",
         %{conn: conn} do
      environment = environment_fixture()
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      {:ok, _} =
        Deployments.deploy(
          Scope.for_person(admin()),
          environment,
          "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger8")
          |> Jason.encode!()
        )

      message = %{
        sequence: 3,
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        id: "event-5",
        published_at: nil,
        parked_at: ~U[2026-12-04 10:00:00Z],
        deliveries: 10,
        reason: nil
      }

      hidden = %{message | sequence: 4, consumer: "payroll_s", application: "payroll"}

      parked = %{
        count: 2,
        counts: nil,
        full: false,
        unseen: 0,
        messages: [message, hidden],
        lost: [],
        requested: []
      }

      taking = %{
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        waiting: 0,
        unacknowledged: 0,
        redelivered: 0,
        since: nil,
        missed_at: nil,
        problems: []
      }

      mock_environment_status({:ok, %{@ready | parked: parked, delivery: [taking]}})
      test = self()

      expect(Ehos.Environments.ClusterMock, :request_parked, fn _environment, [request] ->
        send(test, {:requested, request})
        {:ok, [request.id]}
      end)

      stub(Ehos.Environments.ShownStatusMock, :forget, fn name ->
        send(test, {:forgot, name})
        :ok
      end)

      {:ok, view, _html} = live(conn, ~p"/installation/environments/#{environment.name}")
      render_async(view)

      assert has_element?(view, "#environment-parked-3", "event-5")
      assert has_element?(view, "#environment-parked-3", "2026-12-04 10:00 UTC")
      refute has_element?(view, "#environment-parked-4")

      view |> element("#environment-parked-3-deliver") |> render_click()

      assert_received {:requested,
                       %{
                         action: :deliver,
                         consumer: "ledger8_sinvoices",
                         sequence: 3,
                         parked_id: "event-5"
                       }}

      assert render(view) =~ "EHOS recorded your request to deliver the message again."
      # Every page shows the request at its next read of the cluster.
      assert_received {:forgot, name} when name == environment.name

      assert render(view) =~
               "no message of this durable consumer shows &quot;requested&quot;, ask again."

      {:ok, view, _html} =
        live(
          log_in_person(conn, platform_viewer_fixture()),
          ~p"/installation/environments/#{environment.name}"
        )

      render_async(view)

      refute has_element?(view, "#environment-parked")

      # A crafted request from someone who may not deploy here is refused, and says why.
      render_hook(view, "parked", %{
        "action" => "deliver",
        "consumer" => "ledger8_sinvoices",
        "sequence" => "3",
        "parked-id" => "event-5"
      })

      assert render(view) =~ "You cannot deliver again or drop this message."
      refute_received {:forgot, _name}
    end

    @tag evidence: "D-216"
    test "shows a request not done yet, the messages lost, and a drop the cluster did not take",
         %{conn: conn} do
      environment = environment_fixture()
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      {:ok, _} =
        Deployments.deploy(
          Scope.for_person(admin()),
          environment,
          "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger9")
          |> Jason.encode!()
        )

      message = %{
        sequence: 3,
        consumer: "ledger9_sinvoices",
        application: "ledger9",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger9.books:inbox:invoices",
        id: "event-5",
        published_at: nil,
        parked_at: ~U[2026-12-04 10:00:00Z],
        deliveries: 10,
        reason: "not published by a bus proxy"
      }

      parked = %{
        count: 3,
        counts: nil,
        full: true,
        unseen: 0,
        # A message parked without an id is named by its sequence alone.
        # Rows 4 and 5 are of the consumer whose request to deliver all again waits on row 4.
        messages: [
          %{message | id: "", consumer: "ledger9_spayments"},
          %{message | sequence: 4, id: "event-6"},
          %{message | sequence: 5, id: "event-7"}
        ],
        lost: [
          %{message | sequence: nil, reason: nil},
          %{message | sequence: nil, reason: "the message is larger than NATS takes"}
        ],
        requested: [
          %{
            id: "r-1",
            action: :deliver,
            consumer: "ledger9_sinvoices",
            sequence: nil,
            parked_id: nil,
            parked_at: nil,
            waiting:
              "Delivering the message again would push out a message that another subscriber of the publisher has not taken.",
            waiting_sequence: 4
          }
        ]
      }

      mock_environment_status({:ok, %{@ready | parked: parked}})

      test = self()

      # #2129: the decision stands, and the poller writes the request on a later pass.
      expect(Ehos.Environments.ClusterMock, :request_parked, fn _environment, [request] ->
        send(test, {:requested, request})
        {:error, :conflict}
      end)

      {:ok, view, _html} = live(conn, ~p"/installation/environments/#{environment.name}")
      render_async(view)

      assert has_element?(view, "#environment-parked-4-requested")
      # D-218: why the operator did not do the request yet.
      assert has_element?(view, "#environment-parked-4-waiting", "would push out a message")
      refute has_element?(view, "#environment-parked-3-waiting")
      # Why it waits names row 4's copy alone: row 5 shows only that a request covers it.
      assert has_element?(view, "#environment-parked-5-requested")
      refute has_element?(view, "#environment-parked-5-waiting")
      refute has_element?(view, "#environment-parked-5-drop")
      # A request that waits leaves the message to drop.
      assert has_element?(view, "#environment-parked-4-drop")
      refute has_element?(view, "#environment-parked-4-deliver")
      assert has_element?(view, "#environment-parked-lost-1")
      # #2124: why EHOS could not park a message, when NATS said it.
      refute has_element?(view, "#environment-parked-lost-0-reason")

      assert has_element?(
               view,
               "#environment-parked-lost-1-reason",
               "the message is larger than NATS takes"
             )

      assert has_element?(view, "#environment-parked-3", "not published by a bus proxy")

      capture_log(fn ->
        view |> element("#environment-parked-3-drop") |> render_click()
      end)

      assert render(view) =~ "EHOS recorded your request to drop the message."
      assert_received {:requested, %{action: :drop, sequence: 3, parked_id: ""}}
    end

    # D-65: a deployment there moved, by the poller, while the page was open.
    test "reads what is deployed there again when a deployment there moves", %{conn: conn} do
      environment = environment_fixture()
      default_binding_fixture(environment, resource_fixture(serves: :non_production))
      mock_environment_status_not_found()

      mock_apply_application_ok()

      mock_apply_deployment_ok()

      image = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

      {:ok, deployment} =
        Deployments.deploy(
          Scope.for_person(admin()),
          environment,
          image,
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger8")
          |> Jason.encode!()
        )

      {:ok, view, _html} = live(conn, ~p"/installation/environments/#{environment.name}")
      assert has_element?(view, "#deployed-ledger8-state", "activating")

      status = %{
        "deployment" => deployment.id,
        "image" => deployment.image_digest,
        "conditions" => [%{"type" => "Available", "status" => "True"}]
      }

      assert [_active] =
               Deployments.reconcile(
                 %{deployment.object => %{"spec" => deployment.spec, "status" => status}},
                 pending_after: 30_000
               )

      assert has_element?(view, "#deployed-ledger8-state", "active")
    end

    test "sends an unknown or removed environment back to the list", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/installation/environments", flash: flash}}} =
               live(conn, ~p"/installation/environments/nowhere")

      assert flash["error"] =~ "No environment has the name nowhere."
    end
  end

  defp admin do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    person
  end

  defp mock_environment_statuses(statuses),
    do: stub(ClusterMock, :environment_statuses, fn -> statuses end)

  defp mock_environment_statuses_once,
    do: expect(ClusterMock, :environment_statuses, 1, fn -> {:ok, %{}} end)

  defp mock_environment_status(status),
    do: stub(ClusterMock, :environment_status, fn _name -> status end)

  defp mock_environment_status(name, status),
    do: stub(ClusterMock, :environment_status, fn ^name -> status end)

  defp mock_delete_environment_once(name),
    do: expect(ClusterMock, :delete_environment, fn ^name -> :ok end)
end

defmodule EhosWeb.ApplicationDeploymentsLiveTest do
  # D-53 in the console: an environment's tab on an application's page, with the deployment in
  # force and those before it, each with why it failed or was refused (FM-21).
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.DomainFeed
  alias Ehos.DomainFeed.{RenderImpl, RenderMock}
  alias Ehos.DomainFeedFixtures
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-53"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @failing "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    staging = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()
    mock_apply_deployment_refusing(@failing)

    {:ok, in_force} = Deployments.deploy(admin, target, @image, File.read!(@v2))
    {:error, {:cluster_refused, failed}} = Deployments.deploy(admin, target, @failing, v2())
    {:error, :unbound} = Deployments.deploy(admin, staging, @image, v2())

    %{
      admin: admin,
      target: target,
      staging: staging,
      in_force: in_force,
      failed: failed,
      application: Applications.get_application_by_name("ledger")
    }
  end

  defp v2, do: File.read!(@v2)

  defp operator(conn) do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    log_in_person(conn, operator)
  end

  test "opens to a deployer who may not register, at the overview", c do
    conn = operator(c.conn)
    {:ok, view, _html} = live(conn, ~p"/applications/ledger")

    refute has_element?(view, "#object-tab-access")
    refute has_element?(view, "#versions-tab")
    # D-223: the overview first, with what runs in production and the ephemeral environments.
    assert has_element?(view, "#object-tab-overview[aria-current='page']")
    assert has_element?(view, "#object-tab-promotions")
    assert has_element?(view, "#in-production")
    # The ephemeral environments are in the order of their names.
    [first, second] = Enum.sort_by([c.target, c.staging], & &1.name)
    assert has_element?(view, "#ephemeral #ephemeral-#{first.name} + #ephemeral-#{second.name}")

    {:ok, view, _html} =
      view
      |> element("#ephemeral-#{c.target.name} a")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(view, "#in-force-image", @image)
    assert has_element?(view, "#in-force-manifest", c.in_force.manifest_digest)
    assert has_element?(view, "#in-force-state", "activating")
    assert has_element?(view, "#in-force-address-0", "https://ledger.#{c.target.name}.")
    assert has_element?(view, "#deployment-#{c.failed.id}-state", "failed")
    assert has_element?(view, "#deployment-#{c.failed.id}-failure", "spec.image")

    assert has_element?(
             view,
             "#deploy[href='/deploy?environment=#{c.target.name}']"
           )
  end

  # #802: a row of "Before" says which deployment came next, and what that one changed.
  test "says for each deployment before which came next, and what it changed", c do
    {:ok, last} = Deployments.deploy(c.admin, c.target, @image, v2())

    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(view, "#in-force-image", @image)
    first = "#deployment-#{c.in_force.id}-next"
    assert has_element?(view, first, "Followed by deployment #{String.slice(c.failed.id, 0, 8)}")
    assert has_element?(view, "#{first} a[href='#deployment-#{c.failed.id}']")
    assert has_element?(view, first, "a new image")

    failed = "#deployment-#{c.failed.id}-next"
    assert has_element?(view, failed, "Followed by the current deployment")
    assert has_element?(view, "#{failed} a[href='#deployments']")
    assert has_element?(view, failed, "a new image")
    refute has_element?(view, "#deployment-#{last.id}-next")
    refute has_element?(view, "#in-force-promotion")
    assert has_element?(view, "#before-explained", "Each row names the next deployment")
  end

  test "says why the card Before is empty where nothing else was deployed", c do
    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(view, "#before #deployment-#{c.failed.id}")
    refute has_element?(view, "#before-empty")

    other = environment_fixture()

    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{other.name}")

    assert has_element?(view, "#no-deployment")
    assert has_element?(view, "#before-empty #no-past-deployments", "No other deployments")
    refute has_element?(view, "#past-deployments")
  end

  # D-105: production's tab offers a promotion, never a deployment.
  @tag evidence: "D-105"
  test "offers production's tab a promotion of a candidate, not Deploy", c do
    production = environment_fixture(%{type: "production"})

    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{production.name}")

    refute has_element?(view, "#deploy")

    # #758: one way there, said where what runs is shown; the application's link is above the tabs.
    refute has_element?(view, "#promote")

    assert has_element?(
             view,
             "#in-force-explained",
             "In production, only a promotion deploys a new image"
           )

    assert has_element?(
             view,
             "#in-force-explained",
             "makes the roles of the candidate the current roles"
           )

    refute has_element?(view, "#production-promotions")
    assert has_element?(view, "#object-tab-promotions[href='/applications/ledger/promotions']")
    assert has_element?(view, "#before-explained", "refused before they ran")
  end

  # D-65: the deployment in force moved, by the poller, while its tab was open.
  test "reads the open tab again when one of the application's deployments there moves", c do
    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(view, "#in-force-state", "activating")

    status = %{
      "deployment" => c.in_force.id,
      "image" => c.in_force.image_digest,
      "conditions" => [%{"type" => "Available", "status" => "True"}]
    }

    objects = %{c.in_force.object => %{"spec" => c.in_force.spec, "status" => status}}
    assert [_active] = Deployments.reconcile(objects, pending_after: 30_000)

    assert has_element?(view, "#in-force-state", "active")
  end

  test "shows a refusal from the record, with why", c do
    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.staging.name}")

    refusal = Repo.get_by!(Event, action: "deployment.deploy", outcome: :refused)

    assert has_element?(view, "#no-deployment")
    # #760: what the section shows is said with nothing in force too.
    assert has_element?(view, "#in-force-explained", "The current deployment runs there")

    assert has_element?(
             view,
             "#refusal-#{refusal.id}-why",
             "#{c.staging.name} has no resource bound"
           )
  end

  # #1208: production stands first among the environments, apart from the ephemeral ones, and each
  # ephemeral environment says when it expires.
  test "shows production first, apart from the ephemeral environments", c do
    production = environment_fixture(%{name: "zz-production", type: "production"})
    expires_at = ~U[2026-12-01 10:30:00Z]
    {:ok, staging} = Repo.update(Ecto.Changeset.change(c.staging, expires_at: expires_at))

    # An environment named as another's label, or as a fixed tab, is not given that one's id.
    kind = environment_fixture(%{name: "#{staging.name}-kind"})
    builds = environment_fixture(%{name: "builds"})

    conn = operator(c.conn)
    {:ok, view, _html} = live(conn, ~p"/applications/ledger")

    ids =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id]")
      |> LazyHTML.attribute("id")

    assert ids -- Enum.uniq(ids) == []
    {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments")
    assert has_element?(view, "#application-environments-#{kind.name}")
    assert has_element?(view, "#application-environments-#{builds.name}")
    assert has_element?(view, "#object-tab-promotions")

    # Production first; the ephemeral environments after it, each saying when it expires.
    rows = "#application-environments-list > tr"
    assert has_element?(view, "#{rows}:first-child#application-environments-#{production.name}")
    assert has_element?(view, "#application-environments-#{production.name}", "production")

    assert has_element?(
             view,
             "#application-environments-#{staging.name}",
             "2026-12-01 10:30"
           )

    # On an environment's page, the switcher puts production apart from the ephemeral ones.
    {:ok, view, _html} = live(conn, ~p"/applications/ledger/environments/#{staging.name}")
    assert has_element?(view, "#level-switcher-#{production.name}")
    assert has_element?(view, "#level-switcher-#{staging.name}[aria-current='page']")
  end

  test "keeps the versions for a holder of ehos.application.register, and the tabs beside them",
       c do
    conn = log_in_person(c.conn, c.admin.person)
    {:ok, view, _html} = live(conn, ~p"/applications/ledger/access")

    assert has_element?(view, "#object-tab-access[aria-current='page']")
    assert has_element?(view, "#versions-tab")
    refute has_element?(view, "#deployments")

    {:ok, view, _html} =
      view
      |> element("#object-tab-environments")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/ledger/environments")

    path = ~p"/applications/ledger/environments/#{c.target.name}"

    {:ok, view, _html} =
      view
      |> element("#application-environments-#{c.target.name} a[href='#{path}']")
      |> render_click()
      |> follow_redirect(conn, path)

    assert has_element?(view, "#in-force-image", @image)
    refute has_element?(view, "#versions-tab")
  end

  test "shows someone bound in one environment only that environment's tab", c do
    bound = person_fixture()

    bind_role(
      bound,
      "ehos.application_administrator",
      {:application, c.application.id, c.target.id}
    )

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, bound),
        ~p"/applications/ledger/environments/#{c.target.name}"
      )

    assert has_element?(view, "#object-tab-access")
    assert has_element?(view, "#level-switcher-#{c.target.name}")
    refute has_element?(view, "#level-switcher-#{c.staging.name}")
    assert has_element?(view, "#deploy")
  end

  test "sends back someone who may see no deployment of it there", c do
    assert {:error, {:live_redirect, %{to: "/applications/ledger", flash: flash}}} =
             live(operator(c.conn), ~p"/applications/ledger/environments/elsewhere")

    assert flash["error"] =~ "cannot see ledger in elsewhere"
  end

  test "is refused to someone who holds neither capability for it, and recorded", c do
    conn = log_in_person(c.conn, person_fixture())

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => error}}}} =
             live(conn, ~p"/applications/ledger")

    assert error =~ "one of ehos.application.register, ehos.application.deploy"

    assert %Event{capability: "ehos.application.register", details: details} =
             Repo.get_by(Event, action: "page.open")

    assert details["or"] == ["ehos.application.deploy"]
  end

  test "sends a deployer to the home page for an application that does not exist", c do
    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             live(operator(c.conn), ~p"/applications/nothing")

    assert flash["error"] == "No application is named nothing."
  end

  test "gives each public address of the deployment in force its own element", c do
    with_api =
      File.read!(@v2)
      |> Jason.decode!()
      |> update_in(["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002, "public" => true}]))
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, with_api)

    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.target.name}")

    # The manifest's canonical form orders its entries.
    for host <- ["ledger", "ledger-api"],
        do:
          assert(has_element?(view, "#in-force-addresses a", "https://#{host}.#{c.target.name}."))

    assert has_element?(view, "#in-force-address-0")
    assert has_element?(view, "#in-force-address-1")
  end

  test "says a deployment in force serves nothing public", c do
    private =
      File.read!(@v2)
      |> Jason.decode!()
      |> put_in(["serves"], [%{"name" => "web", "port" => 4000, "public" => false}])
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, private)

    {:ok, view, _html} =
      live(operator(c.conn), ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(view, "#no-address")
    refute has_element?(view, "#in-force-address-0")
  end

  @tag evidence: "D-EI"
  test "says why EHOS wrote no description of the business of the deployment in force", c do
    feed = DomainFeedFixtures.feed(c.admin.person)
    path = ~p"/applications/#{feed.application}/environments/#{feed.environment}"
    conn = log_in_person(c.conn, c.admin.person)
    described = DomainFeedFixtures.activated(feed, [DomainFeedFixtures.graph(feed, "Books")])
    assert DomainFeed.render_next() == {:rendered, :item}

    {:ok, view, _html} = live(conn, path)
    assert has_element?(view, "#in-force-image", described.image)
    refute has_element?(view, "#in-force-undescribed")

    failed = DomainFeedFixtures.activated(feed, [DomainFeedFixtures.graph(feed, "Accounts")])
    {:ok, view, _html} = live(conn, path)
    assert has_element?(view, "#in-force-image", failed.image)
    refute has_element?(view, "#in-force-undescribed")

    # The description fails while the page is open, and its next refresh says so.
    mock_description_too_large()
    assert DomainFeed.render_next(render: RenderMock) == {:retry, "too_large"}
    assert DomainFeed.render_next(render: RenderMock) == {:retry, "too_large"}
    assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}
    send(view.pid, :refresh)
    assert has_element?(view, "#in-force-undescribed[data-reason='too_large']")
  end

  @tag evidence: "D-EI"
  test "says why EHOS refused the export document of the deployment in force, while it is paused",
       c do
    path = ~p"/applications/ledger/environments/#{c.target.name}"
    exporting = Ehos.EiExportFixtures.export_bytes()
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2(), ei_export: exporting)

    {:ok, view, _html} = live(operator(c.conn), path)
    assert has_element?(view, "#in-force-image")
    refute has_element?(view, "#in-force-export-paused")

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2(), ei_export: "[]")

    {:ok, view, _html} = live(operator(c.conn), path)
    # An ephemeral environment exports nothing: the candidate would pause it in production.
    assert has_element?(view, "#in-force-export-paused", "If you promote it")

    assert has_element?(
             view,
             ".in-force-export-reason",
             "export document: the export document must be a JSON object"
           )

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2(), ei_export: exporting)
    {:ok, view, _html} = live(operator(c.conn), path)
    refute has_element?(view, "#in-force-export-paused")
  end

  @tag evidence: "D-EI"
  test "says that nothing leaves the production environment whose export is paused", c do
    feed = DomainFeedFixtures.feed(c.admin.person)
    paused = DomainFeedFixtures.deployment(feed, [])
    :ok = DomainFeedFixtures.exports(feed, paused.id, :refused)

    {:ok, view, _html} =
      c.conn
      |> log_in_person(c.admin.person)
      |> live(~p"/applications/#{feed.application}/environments/#{feed.environment}")

    assert has_element?(view, "#in-force-export-paused", "from #{feed.environment}.")
  end

  # What changed and the whole description, each larger than the role `ei` may answer.
  defp mock_description_too_large do
    markdown = String.duplicate("a", DomainFeed.max_answer_bytes())

    too_large = fn [part | _rest] ->
      [%{part | markdown: markdown, bytes: byte_size(markdown)}]
    end

    stub(RenderMock, :digest, &RenderImpl.digest/0)
    stub(RenderMock, :diff, &too_large.(RenderImpl.diff(&1, &2, &3)))
    stub(RenderMock, :document, &too_large.(RenderImpl.document(&1, &2)))
  end

  # The cluster refuses the deployment of `image`, and takes every other.
  defp mock_apply_deployment_refusing(image) do
    stub(ClusterMock, :apply_deployment, fn
      %{"image" => ^image} -> {:error, {:invalid, "spec.image: no"}}
      _deployment -> :ok
    end)
  end
end

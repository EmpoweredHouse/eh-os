defmodule EhosWeb.ApplicationRolesLiveTest do
  # #1129: the Roles tab says which version is the latest, which is in force in each environment
  # and how it came there, which one the deployment in force carries, and what each version
  # changed from the one before it.
  use EhosWeb.ConnCase, async: true, group: :journal_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Deployments
  alias Ehos.Repo

  @moduletag evidence: "D-32"

  @image "ghcr.io/empoweredhouse/journal@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    scope = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    {:ok, deployment} = Deployments.deploy(scope, target, @image, Jason.encode!(journal()))

    # The auditor may also record an entry: the same roles, one of them grown.
    grown =
      journal()
      |> put_in(["offers", "roles", Access.at(0), "capabilities"], [
        "journal.flag_entry",
        "journal.record_entry"
      ])

    {:ok, submitted, :created} = Applications.submit_manifest(scope, Jason.encode!(grown))

    %{
      conn: log_in_person(conn, administrator),
      administrator: administrator,
      scope: scope,
      target: target,
      deployed: Repo.get!(ManifestVersion, deployment.manifest_version_id),
      deployment: deployment,
      submitted: submitted
    }
  end

  defp journal do
    "test/support/fixtures/manifests/ledger.v2.json"
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2("journal")
  end

  test "marks the latest version, and the one in force and deployed in each environment", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    latest = "#versions-#{c.submitted.id}"
    assert has_element?(view, latest <> " .version-latest")
    refute has_element?(view, latest <> " .version-in-force")
    refute has_element?(view, latest <> " .version-deployed")

    deployed = "#versions-#{c.deployed.id}"
    refute has_element?(view, deployed <> " .version-latest")
    # #2386: a preview is counted, so that a badge stays short; its title names each environment.
    in_force = deployed <> ~s( .version-in-force[title="#{c.target.name}"])
    assert has_element?(view, in_force, "in force in 1 preview")
    assert has_element?(view, deployed <> ~s( .version-deployed[title="#{c.target.name}"]))
  end

  test "says how each version arrived, and what it changed from the one before", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    latest = "#versions-#{c.submitted.id}"
    assert has_element?(view, latest <> " .version-arrived", "Submitted on its own")
    assert has_element?(view, latest <> " .version-arrived", c.administrator.email)

    assert has_element?(
             view,
             latest <> ~s( .role-grown[data-role="journal.auditor"]),
             "gains 1 capability"
           )

    refute has_element?(view, latest <> " .roles-added")

    deployed = "#versions-#{c.deployed.id}"

    assert has_element?(
             view,
             deployed <> " .version-arrived",
             "With a deployment to #{c.target.name}"
           )

    assert has_element?(view, deployed <> " .version-changes[data-first]")

    # Every role is still there, folded.
    assert has_element?(view, latest <> ~s( .all-roles details.role[data-role="journal.clerk"]))

    # #1209: in a row of its own under the version, the table's width, which its row opens.
    detail = latest <> "-detail"
    assert has_element?(view, ~s(#{detail}[hidden] > td[colspan="4"] .all-roles))

    assert has_element?(
             view,
             ~s(#{latest}-toggle[aria-controls="#{String.trim_leading(detail, "#")}"])
           )

    refute has_element?(view, latest <> " > tr:first-child .all-roles")
  end

  # D-41 (#1918): a version's events are authority, so what it changed names them too.
  @tag evidence: "D-41"
  test "says which events a version starts to publish and subscribe to", c do
    eventful =
      journal()
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [
        %{
          "name" => "journal.entry_recorded.v1",
          "fields" => [%{"name" => "entry_id", "type" => "id"}]
        }
      ])
      |> put_in(["needs", "subscribes"], [
        %{"name" => "billing.invoice_issued.v1", "consumers" => ["journal.books:inbox:issued"]}
      ])

    {:ok, version, :created} = Applications.submit_manifest(c.scope, Jason.encode!(eventful))
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")
    latest = "#versions-#{version.id}"

    assert has_element?(view, latest <> " .publications-added", "journal.entry_recorded.v1")
    assert has_element?(view, latest <> " .subscriptions-added", "billing.invoice_issued.v1")
    refute has_element?(view, latest <> " .unchanged")
  end

  test "says that the version in force came with the deployment that carries it", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    row = "#environments-#{c.target.id}"

    assert has_element?(
             view,
             row <> ~s( .put-in-force[data-how="deployment"]),
             c.deployment.id |> String.slice(0, 8)
           )

    assert has_element?(view, row <> ~s( .deployed[data-match="true"]))
  end

  # D-154: the tab has no action of its own; only a deployment puts a version in force.
  @tag evidence: "D-154"
  test "offers no way to put a version in force by hand", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    refute has_element?(view, "#put-in-force-#{c.target.id}")
    refute has_element?(view, "#review-#{c.target.id}")
    refute has_element?(view, "#versions-tab form")
    assert has_element?(view, "#roles-explained", "A deployment puts its manifest")
  end

  # D-154: a version activated by hand before it stays until the next deployment, and is marked.
  test "a version activated by hand is marked, with who made it, until the next deployment", c do
    _event = activated_by_hand(c.scope, c.submitted, c.target)

    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    row = "#environments-#{c.target.id}"

    assert has_element?(
             view,
             row <> ~s( .put-in-force[data-how="activation"]),
             "Activated by hand by #{c.administrator.email}"
           )

    assert has_element?(
             view,
             row <> ~s( .put-in-force[data-how="activation"]),
             "The next deployment puts its own"
           )

    assert has_element?(view, row <> ~s( .deployed[data-match="false"]), "can disagree")

    assert has_element?(
             view,
             ~s(#versions-#{c.submitted.id} .version-in-force[title="#{c.target.name}"]),
             "in force in 1 preview"
           )

    refute has_element?(view, "#versions-#{c.submitted.id} .version-deployed")
    assert has_element?(view, "#versions-#{c.deployed.id} .version-deployed")
    refute has_element?(view, "#versions-#{c.deployed.id} .version-in-force")

    # The next deployment puts its own version in force, and the mark is gone.
    {:ok, next} = Deployments.deploy(c.scope, c.target, @image, Jason.encode!(journal()))
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    assert has_element?(
             view,
             row <> ~s( .put-in-force[data-how="deployment"]),
             String.slice(next.id, 0, 8)
           )

    refute has_element?(view, row <> ~s( .put-in-force[data-how="activation"]))
    assert has_element?(view, row <> ~s( .deployed[data-match="true"]))
  end

  # Someone who holds it in one environment only is not told of another, nor who acted there, nor
  # who submitted a version: the application's own record is not theirs to read.
  test "a holder in one environment is not told of the others, nor of who submitted", c do
    staging = environment_fixture()
    default_binding_fixture(staging, resource_fixture(serves: :non_production))
    staging_admin = person_fixture()

    # The version submitted on its own is deployed there later: it still arrived on its own.
    {:ok, _deployment} =
      Deployments.deploy(
        c.scope,
        staging,
        @image,
        ManifestVersion.document(c.submitted) |> Jason.encode!()
      )

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, c.deployed.application_id, staging.id}
    )

    {:ok, view, _html} =
      build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/journal?tab=roles")

    refute has_element?(view, "#environments-#{c.target.id}")

    deployed = "#versions-#{c.deployed.id} .version-arrived"
    assert has_element?(view, deployed, "With a deployment.")
    refute has_element?(view, deployed, c.target.name)
    refute has_element?(view, deployed, c.administrator.email)

    deployed_here = ~s(#versions-#{c.submitted.id} .version-deployed[title="#{staging.name}"])
    assert has_element?(view, deployed_here, "deployed in 1 preview")

    submitted = "#versions-#{c.submitted.id} .version-arrived"
    assert has_element?(view, submitted, "Submitted on its own.")
    refute has_element?(view, submitted, c.administrator.email)
    refute has_element?(view, "#versions-#{c.deployed.id} .version-deployed")
  end

  test "says that the submitted version only widens a grant rule, and not that nothing changes",
       c do
    granting =
      journal()
      |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
      |> put_in(["offers", "roles", Access.at(0), "capabilities"], [
        "journal.flag_entry",
        "journal.record_entry"
      ])
      |> put_in(["offers", "roles", Access.at(1), "may_grant"], ["journal.auditor"])

    {:ok, version, :created} = Applications.submit_manifest(c.scope, Jason.encode!(granting))

    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    changes = "#versions-#{version.id}"

    assert has_element?(
             view,
             changes <> ~s( .grant-widened[data-role="journal.clerk"]),
             "may now grant journal.auditor"
           )

    refute has_element?(view, changes <> " .unchanged")
  end

  # A version put in force without a record of how, as a decision does inside its own: who and
  # when only.
  test "a version in force with no record of how says only who put it there, and when", c do
    other = environment_fixture()
    {:ok, _details} = Applications.put_version_in_force(c.scope, c.submitted, other)

    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    put = "#environments-#{other.id} .put-in-force"
    assert has_element?(view, put, "Put in force by #{c.administrator.email}")
    refute has_element?(view, put <> "[data-how]")
    assert has_element?(view, "#environments-#{other.id} .deployed[data-match='none']")
  end

  # The tab says which deployment is in force as soon as one moves, without a reload.
  test "the tab reads the roles again when a deployment moves", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")
    assert has_element?(view, ~s(#environments-#{c.target.id} .deployed[data-match="true"]))

    {:ok, _in_force} = put_in_force(c.scope, c.submitted, c.target)
    send(view.pid, {Deployments, :moved, c.deployment})

    assert has_element?(view, ~s(#environments-#{c.target.id} .deployed[data-match="false"]))
  end

  # Someone who holds it for the whole application is told where a version was first deployed,
  # though that environment is removed since.
  test "names the removed environment a version was first deployed to", c do
    Repo.update_all(
      from(e in Ehos.Environments.Environment, where: e.id == ^c.target.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    {:ok, view, _html} = live(c.conn, ~p"/applications/journal?tab=roles")

    assert has_element?(
             view,
             "#versions-#{c.deployed.id} .version-arrived",
             "With a deployment to #{c.target.name}"
           )
  end
end

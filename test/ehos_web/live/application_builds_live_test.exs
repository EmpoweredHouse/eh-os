defmodule EhosWeb.ApplicationBuildsLiveTest do
  # D-146 (#1045): the application's page lists the builds its CI registered, newest first and by
  # ref, with links built from GitHub's token's fields alone, and deploys one to an ephemeral
  # environment of the application where the person may deploy.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Builds.Build
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Landscape
  alias Ehos.Repo

  @moduletag evidence: "D-146"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @commit String.duplicate("c", 40)

  setup :verify_on_exit!

  setup %{conn: conn} do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    {:ok, version, :created} =
      Applications.submit_manifest(Scope.for_person(administrator), File.read!(@v2))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    %{
      conn: log_in_person(conn, administrator),
      administrator: administrator,
      application: application,
      try: ephemeral!(administrator, application, "try-#{System.unique_integer([:positive])}")
    }
  end

  # One of the application's own ephemeral environments, with what ledger needs bound there.
  defp ephemeral!(administrator, application, name) do
    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "sandbox-#{System.unique_integer([:positive])}"
      })

    environment = environment_fixture(%{name: name})

    Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
      set: [
        application_id: application.id,
        template_id: template.id,
        expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
      ]
    )

    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    Repo.get!(Environment, environment.id)
  end

  defp build!(c, token, stated \\ %{}) do
    build =
      Repo.insert!(
        struct(
          Build,
          Map.merge(
            %{
              application_id: c.application.id,
              image: @image,
              image_digest: "sha256:" <> String.duplicate("b", 64),
              manifest: File.read!(@v2),
              manifest_digest: "sha256:" <> String.duplicate("d", 64),
              bundle_digest: String.duplicate("e", 64),
              stated: stated,
              registered_by_id: c.administrator.id,
              registered_at: DateTime.utc_now()
            },
            token
          )
        )
      )

    {:ok, set} = Landscape.read("ledger", [ledger_graph()])
    :ok = Landscape.keep_for_build(build.id, build.application_id, set)
    build
  end

  defp run(run_id, ref \\ "refs/heads/main"),
    do: %{
      repository_id: 7,
      repository: "EmpoweredHouse/ledger",
      ref: ref,
      commit: @commit,
      event: "push",
      run_id: run_id,
      run_attempt: 1
    }

  test "lists the builds, newest first, the token's fields linked and what was stated as text",
       c do
    older = build!(c, run(40), %{"title" => "Lend a book", "author" => "Ada"})

    newer =
      build!(c, run(41), %{
        "title" => "Pay invoices in złoty",
        "author" => "Zoë Müller",
        "committed_at" => "2026-10-27T09:12:00Z"
      })

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger?#{[tab: "builds"]}")

    assert has_element?(view, "#tab-builds")
    page = view |> render() |> LazyHTML.from_document()
    ids = page |> LazyHTML.query("#builds-list tr[id^='build-']") |> LazyHTML.attribute("id")
    assert ids == ["build-#{newer.id}", "build-#{older.id}"]

    source = "#build-source-#{newer.id}"

    assert has_element?(
             view,
             "#{source} a[href='https://github.com/EmpoweredHouse/ledger/commit/#{@commit}']"
           )

    assert has_element?(
             view,
             "#{source} a[href='https://github.com/EmpoweredHouse/ledger/actions/runs/41/attempts/1']"
           )

    assert has_element?(view, "#{source}-stated", "Stated by the run")
    assert has_element?(view, "#{source}-stated", "Pay invoices in złoty")
    assert has_element?(view, "#{source}-stated", "Zoë Müller, 2026-10-27 09:12 UTC")
    # A stated field is never a link.
    refute has_element?(view, "#{source}-stated a")
  end

  test "shows a person's build as stated by them, with no token's link", c do
    build =
      build!(c, %{}, %{"title" => "Try a fix", "commit" => @commit, "ref" => "refs/heads/main"})

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger?#{[tab: "builds"]}")

    assert has_element?(
             view,
             "#build-source-#{build.id}-stated",
             "Stated by #{c.administrator.email}"
           )

    refute has_element?(view, "#build-source-#{build.id} a")
  end

  test "filters the builds by a ref GitHub's token named", c do
    main = build!(c, run(41))
    pull = build!(c, run(42, "refs/pull/7/merge"))

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger?#{[tab: "builds"]}")

    view |> element("#builds-filter") |> render_change(%{"ref" => "refs/pull/7/merge"})
    assert_patch(view, ~p"/applications/ledger?#{[tab: "builds", ref: "refs/pull/7/merge"]}")

    assert has_element?(view, "#build-#{pull.id}")
    refute has_element?(view, "#build-#{main.id}")
    assert has_element?(view, "#build-source-#{pull.id}", "pull request #7")
  end

  test "deploys a build to an ephemeral environment of the application, and opens its tab", c do
    build = build!(c, run(41))

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger?#{[tab: "builds"]}")

    view
    |> form("#deploy-build-#{build.id}", %{"environment" => c.try.name})
    |> render_submit(%{"build" => build.id})

    assert_patch(view, ~p"/applications/ledger?#{[environment: c.try.name]}")

    assert %Deployment{build_id: build_id} =
             Repo.one!(from d in Deployment, where: d.environment_id == ^c.try.id)

    assert build_id == build.id
  end

  test "offers no deployment to someone who may deploy in none of its ephemeral environments",
       c do
    build = build!(c, run(41))
    reader = person_fixture()
    bind_role(reader, "ehos.process_owner", {:application, c.application.id})

    bind_role(
      reader,
      "ehos.application_administrator",
      {:application, c.application.id, environment_fixture().id}
    )

    {:ok, view, _html} =
      live(log_in_person(build_conn(), reader), ~p"/applications/ledger?#{[tab: "builds"]}")

    assert has_element?(view, "#build-#{build.id}")
    refute has_element?(view, "#deploy-build-#{build.id}")

    # Sent anyway, it is refused and deploys nothing.
    render_hook(view, "deploy_build", %{"build" => build.id, "environment" => c.try.name})
    refute Repo.exists?(from d in Deployment, where: d.build_id == ^build.id)
  end

  test "says there is no build yet", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger?#{[tab: "builds"]}")
    assert has_element?(view, "#no-builds", "registers each build it publishes")
    refute has_element?(view, "#builds-filter")
  end
end

defmodule EhosWeb.BuildVersionsLiveTest do
  # D-146 (#1045): wherever a version is listed, a deployment made from a build shows its build,
  # and a promotion's review lists the commits between production's and the candidate's, as the
  # candidate's run stated them, to whoever sees production's side.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Hammox
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Repo

  @moduletag evidence: "D-146"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @running String.duplicate("a", 40)
  @between String.duplicate("b", 40)
  @candidate String.duplicate("c", 40)

  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, application.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, application.id})

    template = "sandbox-#{System.unique_integer([:positive])}"
    {:ok, created} = Templates.create(admin, %{"name" => template})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, created, resource_fixture(serves: :non_production))

    c = %{
      developer: developer,
      owner: owner,
      production: production,
      application: application,
      template: template
    }

    # Production runs main's build of @running, promoted from an ephemeral environment.
    running = built!(c, @running, %{"title" => "What production runs"})

    {:ok, promotion} =
      Promotions.request(Scope.for_person(developer), "ledger", running.id, production.name)

    {:ok, %{deployment: in_production}} =
      Promotions.approve(Scope.for_person(owner), promotion.id)

    active!(in_production)

    candidate =
      built!(c, @candidate, %{
        "title" => "Pay invoices in złoty",
        "author" => "Zoë Müller",
        "commits" => [
          %{"commit" => @between, "title" => "Lend a book for longer"},
          %{"commit" => @running, "title" => "What production runs"}
        ]
      })

    {:ok, asked} =
      Promotions.request(Scope.for_person(developer), "ledger", candidate.id, production.name)

    Map.merge(c, %{candidate: candidate, promotion: asked, in_production: in_production})
  end

  defp active!(deployment),
    do:
      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])

  # A build of main of `commit`, deployed by its id to an ephemeral environment of its own and
  # seen running.
  defp built!(c, commit, stated, token \\ :pipeline) do
    run =
      if token == :pipeline,
        do: %{
          repository_id: 7,
          repository: "EmpoweredHouse/ledger",
          ref: "refs/heads/main",
          commit: commit,
          event: "push",
          run_id: System.unique_integer([:positive]),
          run_attempt: 1
        },
        else: %{}

    build =
      Repo.insert!(
        %Build{
          application_id: c.application.id,
          image: @image,
          image_digest: "sha256:" <> String.duplicate("a", 64),
          manifest: File.read!(@v2),
          manifest_digest: "sha256:" <> String.duplicate("d", 64),
          bundle_digest: String.duplicate("e", 64),
          stated: stated,
          registered_by_id: c.developer.id,
          registered_at: DateTime.utc_now()
        }
        |> Map.merge(run)
      )

    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.developer), %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => c.template
      })

    {:ok, deployment} =
      Deployments.deploy_build(
        Scope.for_person(c.developer),
        environment,
        "ledger",
        {:id, build.id}
      )

    active!(deployment)
    Repo.reload!(deployment)
  end

  defp as(person), do: build_conn() |> log_in_person(person)

  defp api(person, path) do
    {:ok, %{token: token}} = ehos_credential(person)
    build_conn() |> put_req_header("authorization", "Bearer #{token}") |> get(path)
  end

  defp requested(c, deployment) do
    {:ok, promotion} =
      Promotions.request(
        Scope.for_person(c.developer),
        "ledger",
        deployment.id,
        c.production.name
      )

    promotion
  end

  test "a candidate made from a build shows its build, its title stated by the run", c do
    {:ok, view, _html} = c.owner |> as() |> live(~p"/applications/ledger/promotions")

    source = "#build-source-#{c.candidate.build_id}"
    assert has_element?(view, "#{source}[data-kind='build']")
    assert has_element?(view, "#{source}-stated", "Pay invoices in złoty")
    assert has_element?(view, "#{source}-stated", "Zoë Müller")
    assert has_element?(view, "#{source} a[href$='/commit/#{@candidate}']")
  end

  test "a promotion's review shows the candidate's build, and the commits it brings", c do
    {:ok, view, _html} =
      c.owner |> as() |> live(~p"/applications/ledger/promotions/#{c.promotion.id}")

    assert has_element?(view, "#review-source[data-kind='build']")
    assert has_element?(view, "#review-compare[href$='/compare/#{@running}...#{@candidate}']")
    assert has_element?(view, "#review-change-#{@candidate}", "Pay invoices in złoty")
    assert has_element?(view, "#review-change-#{@between}", "Lend a book for longer")
    refute has_element?(view, "#review-change-#{@running}")
    # A stated commit is never a link: the comparison is what a reader checks it against.
    refute has_element?(view, "#review-changes a")
  end

  test "the commits it brings are production's side, hidden from who does not act there", c do
    tester = person_fixture()

    bind_role(
      tester,
      "ehos.application_administrator",
      {:application, c.application.id, c.candidate.environment_id}
    )

    {:ok, view, _html} =
      tester |> as() |> live(~p"/applications/ledger/promotions/#{c.promotion.id}")

    assert has_element?(view, "#review-source[data-kind='build']")
    refute has_element?(view, "#review-changes")
    refute has_element?(view, "#review-compare")
  end

  test "production's deployment in force shows the build it was promoted from", c do
    {:ok, view, _html} =
      c.developer |> as() |> live(~p"/applications/ledger/environments/#{c.production.name}")

    assert has_element?(view, "#in-force-source[data-kind='build']")
    assert has_element?(view, "#in-force-source-stated", "What production runs")
  end

  test "a deployment made from files shows its source as before, and the build before it its build",
       c do
    environment = Repo.get!(Ehos.Environments.Environment, c.candidate.environment_id)

    {:ok, _files} =
      Deployments.deploy(Scope.for_person(c.developer), environment, @image, File.read!(@v2))

    {:ok, view, _html} =
      c.developer |> as() |> live(~p"/applications/ledger/environments/#{environment.name}")

    refute has_element?(view, "#in-force-source[data-kind='build']")
    assert has_element?(view, "#deployment-#{c.candidate.id}-source[data-kind='build']")
    # The past deployment says its build in short, and where it came from opens under the row.
    assert has_element?(view, "#deployment-#{c.candidate.id}-build", "Pay invoices in złoty")
    assert has_element?(view, "#deployment-#{c.candidate.id}-toggle[aria-expanded=false]")
    assert has_element?(view, "#deployment-#{c.candidate.id}-detail[hidden] [data-kind='build']")
  end

  test "the API gives the commits it brings and the candidate's build, as the review shows", c do
    review = c.owner |> api("/api/v1/promotions/#{c.promotion.id}") |> json_response(200)

    assert review["build"] == c.candidate.build_id

    assert review["changes"] == [
             %{"commit" => @candidate, "title" => "Pay invoices in złoty"},
             %{"commit" => @between, "title" => "Lend a book for longer"}
           ]

    listed = c.owner |> api("/api/v1/applications/ledger/promotions") |> json_response(200)
    assert %{"build" => build} = Enum.find(listed["candidates"], &(&1["id"] == c.candidate.id))
    assert build == c.candidate.build_id
  end

  test "lists each commit once, the candidate's own title null when its run stated none", c do
    twice =
      built!(c, @candidate, %{
        "commits" => [
          %{"commit" => @candidate, "title" => "Its own, again"},
          %{"commit" => @between, "title" => "Lend a book for longer"},
          %{"commit" => @between, "title" => "Lend a book for longer"},
          %{"commit" => @running, "title" => "What production runs"}
        ]
      })

    {:ok, review} = Promotions.review(Scope.for_person(c.owner), requested(c, twice).id)
    assert Enum.map(review.changes, & &1.commit) == [@candidate, @between]
    assert hd(review.changes).title == nil
  end

  test "lists none when the candidate runs production's commit", c do
    same = built!(c, @running, %{"title" => "What production runs, built again"})

    {:ok, view, _html} =
      c.owner |> as() |> live(~p"/applications/ledger/promotions/#{requested(c, same).id}")

    assert has_element?(view, "#review-changes-none", "runs the same commit as production")
    refute has_element?(view, "#review-changes")
  end

  test "a person's build that stated only its title is shown where its source is none", c do
    stated = built!(c, nil, %{"title" => "Tried by hand"}, :person)
    assert stated.source == nil

    {:ok, view, _html} =
      c.owner |> as() |> live(~p"/applications/ledger/promotions/#{requested(c, stated).id}")

    assert has_element?(view, "#review-source-stated", "Stated by #{c.developer.email}")
    refute has_element?(view, "#review-changes")

    environment = Repo.get!(Ehos.Environments.Environment, stated.environment_id)

    {:ok, view, _html} =
      c.developer |> as() |> live(~p"/applications/ledger/environments/#{environment.name}")

    assert has_element?(view, "#in-force-source-stated", "Tried by hand")
  end

  test "the listings read no build's stated commits; the review does", c do
    environment = Repo.get!(Ehos.Environments.Environment, c.candidate.environment_id)

    {:ok, history} =
      Deployments.history(Scope.for_person(c.developer), c.application, environment)

    refute Map.has_key?(history.in_force.deployment.build.stated, "commits")
    assert history.in_force.deployment.build.stated["title"] == "Pay invoices in złoty"

    {:ok, overview} = Promotions.overview(Scope.for_person(c.owner), "ledger")
    candidate = Enum.find(overview.candidates, &(&1.deployment.id == c.candidate.id))
    refute Map.has_key?(candidate.deployment.build.stated, "commits")

    {:ok, review} = Promotions.review(Scope.for_person(c.owner), c.promotion.id)
    assert [_, _] = review.promotion.candidate.build.stated["commits"]
  end

  test "a person's build that stated nothing shows no origin", c do
    nothing = built!(c, nil, %{}, :person)

    {:ok, view, _html} =
      c.owner |> as() |> live(~p"/applications/ledger/promotions/#{requested(c, nothing).id}")

    refute has_element?(view, "#review-source")
  end
end

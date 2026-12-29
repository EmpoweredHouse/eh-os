defmodule Ehos.PromotionsTest do
  # D-105: a candidate, a deployment active in an ephemeral environment of its application, is
  # promoted to a production environment: a promotion of its own, requested by someone who may
  # deploy there and approved by someone else who holds ehos.release.approve there, whose approval
  # decides production's deployment from the same image and manifest, against production.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.OpenBao
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment, Promotion, Refusal}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Landscape
  alias Ehos.Promotions
  alias Ehos.Promotions.Lookup
  alias Ehos.Resources.Binding

  @moduletag evidence: "D-105"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    # Who deploys the candidate and asks for its promotion, and the process owner, apart.
    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, application.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, application.id})

    mock_apply_application_ok()
    mock_apply_deployment_reported()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    c = %{
      admin: admin,
      v1: version,
      developer: Scope.for_person(developer),
      owner: Scope.for_person(owner),
      owner_person: owner,
      production: production,
      application: application,
      template: template
    }

    ephemeral = ephemeral(c, "try-#{System.unique_integer([:positive])}")
    Map.merge(c, %{ephemeral: ephemeral, candidate: candidate(c, ephemeral)})
  end

  defp ephemeral(c, name) do
    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.developer, %{
        "name" => name,
        "application" => "ledger",
        "template" => c.template.name
      })

    environment
  end

  # Deployed by the developer and seen running: active, as the poller makes it from the status the
  # operator writes.
  defp candidate(c, environment, image \\ @image, documents \\ []) do
    {:ok, deployment} =
      Deployments.deploy(c.developer, environment, image, File.read!(@v2), documents: documents)

    assert_received {:written, _spec}
    activated(deployment)
  end

  # A deployment whose objects a task writes, once it has written them.
  defp written(deployment) do
    assert_receive {:written, %{"deployment" => id}} when id == deployment.id, 5_000

    Enum.find_value(1..50, fn _attempt ->
      moved = Repo.reload!(deployment)
      if moved.state == :pending, do: Process.sleep(20) && nil, else: moved
    end) || flunk("the deployment's objects were written, and it stayed pending")
  end

  defp activated(deployment) do
    object = %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => %{
          "deployment" => deployment.id,
          "image" => deployment.image_digest,
          "conditions" => [
            %{"type" => "Available", "status" => "True", "reason" => "Available"},
            %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}
          ]
        }
      }
    }

    _moved = Deployments.reconcile(object, pending_after: 30_000)
    %Deployment{state: :active} = Repo.reload!(deployment)
  end

  # D-123: ledger's domain graph document, and one of a version EHOS does not read.
  defp graph_documents, do: [ledger_graph(), ledger_graph_of_version(2)]

  defp request(c, scope \\ nil, candidate \\ nil, environment \\ nil),
    do:
      Promotions.request(
        scope || c.developer,
        "ledger",
        (candidate || c.candidate).id,
        (environment || c.production).name
      )

  # D-146: a build of main by its pipeline's run, its commit `commit`, with what the run stated.
  defp build!(c, commit, stated) do
    Repo.insert!(%Ehos.Builds.Build{
      application_id: c.application.id,
      image: @later,
      image_digest: "sha256:" <> String.duplicate("b", 64),
      manifest: File.read!(@v2),
      manifest_digest: "sha256:" <> String.duplicate("d", 64),
      bundle_digest: String.duplicate("e", 64),
      repository_id: 7,
      repository: "EmpoweredHouse/ledger",
      ref: "refs/heads/main",
      commit: commit,
      event: "push",
      run_id: System.unique_integer([:positive]),
      run_attempt: 1,
      stated: stated,
      registered_by_id: c.developer.person.id,
      registered_at: DateTime.utc_now()
    })
  end

  # A build of `commit` deployed to an ephemeral environment of its own and seen running.
  defp built_candidate!(c, commit, stated) do
    build = build!(c, commit, stated)
    environment = ephemeral(c, "build-#{System.unique_integer([:positive])}")

    {:ok, deployment} =
      Deployments.deploy_build(c.developer, environment, "ledger", {:id, build.id})

    assert_received {:written, _spec}
    activated(deployment)
  end

  # Production running a build of `commit`, promoted and seen running.
  defp promoted_build!(c, commit) do
    {:ok, promotion} = request(c, nil, built_candidate!(c, commit, %{}))
    {:ok, %Promotion{deployment: deployment}} = Promotions.approve(c.owner, promotion.id)
    assert_received {:written, _spec}
    activated(deployment)
  end

  defp requested!(c) do
    {:ok, promotion} = request(c)
    promotion
  end

  defp events(action, outcome),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == ^outcome)

  defp state(promotion), do: Repo.reload!(promotion).state

  # D-220 refuses a label with a variation selector, which a version kept before it may hold.
  defp unreadable!(candidate) do
    version = Repo.get!(Ehos.Applications.ManifestVersion, candidate.manifest_version_id)
    [before, rest] = String.split(version.canonical, "Flag an entry", parts: 2)
    canonical = before <> "Flag an entry\uFE00" <> rest
    Repo.update!(Ecto.Changeset.change(version, canonical: canonical))
  end

  # #2390: the application's v1 manifest, which the setup submitted, kept as what `kept` names.
  defp of_v1!(c, kept),
    do: Repo.update!(Ecto.Changeset.change(kept, manifest_version_id: c.v1.id))

  @v1_refused [
    "a deployment needs an ehos.manifest/v2 or later: an ehos.manifest/v1 says nothing about " <>
      "the workload, what it needs, serves or is probed on"
  ]

  describe "a request" do
    test "keeps the candidate's image and digests, and what is in force in production", c do
      assert {:ok, %Promotion{state: :requested} = promotion} = request(c)

      assert promotion.candidate_id == c.candidate.id
      assert promotion.environment_id == c.production.id
      assert promotion.image == c.candidate.image
      assert promotion.image_digest == c.candidate.image_digest
      assert promotion.manifest_digest == c.candidate.manifest_digest
      assert promotion.authority_digest == c.candidate.authority_digest
      assert promotion.in_force_digest == nil
      assert promotion.requested_by_id == c.developer.person.id

      assert [%Event{details: %{"promotion_id" => id}}] = events("promotion.request", :allowed)
      assert id == promotion.id
    end

    test "by the same person for another candidate withdraws their older one there", c do
      older = requested!(c)
      other = candidate(c, ephemeral(c, "next-#{System.unique_integer([:positive])}"), @later)
      {:ok, newer} = request(c, nil, other)

      assert state(older) == :withdrawn
      assert Repo.reload!(older).reason == "a newer promotion was requested"
      assert state(newer) == :requested
    end

    # #649: three clicks made three requests, each withdrawing the one before.
    test "made again for the same candidate is the request already waiting", c do
      waiting = requested!(c)

      assert {:ok, again} = request(c)
      assert again.id == waiting.id
      assert state(waiting) == :requested
      assert Repo.aggregate(Promotion, :count) == 1

      allowed = events("promotion.request", :allowed)
      assert length(allowed) == 2
      assert [%Event{}] = Enum.filter(allowed, & &1.details["already_waiting"])
    end

    # #649: the approver, who may deploy too, clicked Promote and became the requester.
    test "does not withdraw someone else's waiting request unless asked to replace it", c do
      theirs = requested!(c)
      colleague = person_fixture()

      bind_role(
        colleague,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      colleague = Scope.for_person(colleague)

      assert request(c, colleague) == {:error, {:already_requested, theirs.id}}
      assert state(theirs) == :requested

      assert [%Event{reason: "already_requested", details: %{"waiting" => [id]}}] =
               events("promotion.request", :refused)

      assert id == theirs.id

      # Replacing another than the one waiting is refused again, naming the one waiting; what is
      # not an id names none, and is not recorded.
      for other <- [Ecto.UUID.generate(), "\u0000", %{"id" => theirs.id}] do
        assert Promotions.request(colleague, "ledger", c.candidate.id, c.production.name,
                 replace: other
               ) == {:error, {:already_requested, theirs.id}}
      end

      assert Enum.all?(
               events("promotion.request", :refused),
               &(&1.details["replace"] in [nil] or Ecto.UUID.cast(&1.details["replace"]) != :error)
             )

      assert {:ok, mine} =
               Promotions.request(colleague, "ledger", c.candidate.id, c.production.name,
                 replace: theirs.id
               )

      assert state(theirs) == :withdrawn
      assert Repo.reload!(theirs).decided_by_id == colleague.person.id
      assert state(mine) == :requested
    end

    test "made again by the same person once production moved past it is a new request", c do
      older = requested!(c)

      Repo.update_all(from(p in Promotion, where: p.id == ^older.id),
        set: [in_force_digest: "sha256:" <> String.duplicate("c", 64)]
      )

      assert {:ok, newer} = request(c)
      assert newer.id != older.id
      assert state(older) == :withdrawn
    end

    test "withdraws, without asking, someone else's request production has moved past", c do
      theirs = requested!(c)

      Repo.update_all(from(p in Promotion, where: p.id == ^theirs.id),
        set: [in_force_digest: "sha256:" <> String.duplicate("c", 64)]
      )

      colleague = person_fixture()
      bind_role(colleague, "ehos.application_administrator", {:application, c.application.id})

      assert {:ok, _mine} = request(c, Scope.for_person(colleague))
      assert state(theirs) == :withdrawn
    end

    test "is refused to an environment that is not a production one", c do
      other = ephemeral(c, "other-#{System.unique_integer([:positive])}")
      assert request(c, nil, nil, other) == {:error, :not_production}
      assert [_refused] = events("promotion.request", :refused)
    end

    test "is refused for a deployment that is not active in an ephemeral environment", c do
      {:ok, activating} =
        Deployments.deploy(c.developer, c.ephemeral, @later, File.read!(@v2))

      assert request(c, nil, activating) == {:error, :not_a_candidate}
    end

    test "names an application, an environment and a deployment of it that exist", c do
      assert Promotions.request(c.developer, "nothing", c.candidate.id, c.production.name) ==
               {:error, :not_found}

      assert Promotions.request(c.developer, "ledger", c.candidate.id, "nowhere") ==
               {:error, :not_found}

      assert Promotions.request(c.developer, "ledger", "not-an-id", c.production.name) ==
               {:error, :not_found}

      assert Promotions.approve(c.owner, Ecto.UUID.generate()) == {:error, :not_found}
      assert Promotions.overview(c.owner, "nothing") == {:error, :not_found}
    end

    test "is refused to a workload, which is not a person", c do
      assert request(c, Scope.governance()) == {:error, :forbidden}
    end

    test "is refused to someone who may not deploy in production", c do
      assert request(c, c.owner) == {:error, :forbidden}

      assert [%Event{details: %{"needs" => "ehos.application.deploy"}}] =
               events("promotion.request", :refused)
    end

    test "tells production's refusals only to someone who may deploy there", c do
      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)

      assert request(c, c.owner) == {:error, :forbidden}
      assert [%Event{details: details}] = events("promotion.request", :refused)
      refute Map.has_key?(details, "refusals")
    end

    @tag evidence: "D-237"
    test "is refused when the installation no longer runs the candidate's image, with why", c do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> ["quay.io/acme/"] end)

      assert request(c) == {:error, :image_not_allowed}

      assert [%Event{reason: "image_not_allowed", details: details}] =
               events("promotion.request", :refused)

      assert Map.take(details, ["image", "candidate_id", "allowed_prefixes"]) == %{
               "image" => c.candidate.image,
               "candidate_id" => c.candidate.id,
               "allowed_prefixes" => ["quay.io/acme/"]
             }
    end

    test "is refused when production's deployment would be, saying why (FM-28)", c do
      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)

      assert {:error, {:would_be_refused, [refusal]}} = request(c)
      assert refusal =~ "needs.database"

      assert [%Event{reason: "would_be_refused", details: %{"refusals" => [^refusal]}}] =
               events("promotion.request", :refused)
    end
  end

  describe "an approval" do
    setup c do
      # The version in force in production carries the candidate's authority, so only an approval
      # that expands it needs ehos.application.register.
      {:ok, v2, _} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, v2, c.production)
      %{promotion: requested!(c)}
    end

    test "decides production's deployment from the same image and manifest (FM-26)", c do
      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, c.promotion.id)

      assert_received {:written, spec}
      assert spec["environment"] == c.production.name

      deployment = approved.deployment
      assert deployment.environment_id == c.production.id
      assert deployment.image == c.candidate.image
      assert deployment.image_digest == c.candidate.image_digest
      assert deployment.manifest_digest == c.candidate.manifest_digest
      assert deployment.state == :activating
      # The production deployment is the requester's; the approval the owner's.
      assert deployment.deployed_by_id == c.developer.person.id
      assert approved.decided_by_id == c.owner.person.id
      assert approved.four_eyes
      refute approved.self_approved
      assert Repo.preload(deployment, :promotion).promotion.id == approved.id

      assert [%Event{details: details}] = events("promotion.approve", :allowed)
      assert details["deployment_id"] == deployment.id
      assert details["self_approved"] == false
    end

    test "names the candidate's graph documents and the versions it skipped (D-123)", c do
      documented =
        candidate(
          c,
          ephemeral(c, "graph-#{System.unique_integer([:positive])}"),
          @later,
          graph_documents()
        )

      {:ok, promotion} = request(c, nil, documented)
      assert {:ok, %Promotion{deployment: deployment}} = Promotions.approve(c.owner, promotion.id)

      assert [%{domain: "ledger"}] = carried = Landscape.documents(deployment)
      assert carried == Landscape.documents(documented)
      assert deployment.graph_skipped_versions == [2]
    end

    # D-146 (#1045): production made from main's build, and a candidate whose run stated the commits
    # before it: the review lists those between, as stated, under GitHub's comparison.
    @tag evidence: "D-146"
    test "lists the commits between production's and the candidate's, as the run stated them",
         c do
      running = String.duplicate("a", 40)
      between = String.duplicate("b", 40)
      candidate = String.duplicate("c", 40)

      production = promoted_build!(c, running)

      tried =
        built_candidate!(c, candidate, %{
          "title" => "Pay invoices in złoty",
          "commits" => [
            %{"commit" => between, "title" => "Lend a book for longer"},
            %{"commit" => running, "title" => "What production runs"},
            %{"commit" => String.duplicate("d", 40), "title" => "Older"}
          ]
        })

      {:ok, promotion} = request(c, nil, tried)
      assert {:ok, review} = Promotions.review(c.owner, promotion.id)

      assert review.compare.url =~ "/compare/#{running}...#{candidate}"
      assert production.source["commit"] == running

      assert review.changes == [
               %{commit: candidate, title: "Pay invoices in złoty"},
               %{commit: between, title: "Lend a book for longer"}
             ]

      # Production's side only: someone who acts in an ephemeral environment alone sees neither.
      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.application.id, c.ephemeral.id}
      )

      assert {:ok, unseen} = Promotions.review(Scope.for_person(tester), promotion.id)
      assert unseen.changes == nil
      assert unseen.compare == nil
    end

    @tag evidence: "D-146"
    test "lists no commit when production's is not among those the candidate's run stated", c do
      _production = promoted_build!(c, String.duplicate("a", 40))
      tried = built_candidate!(c, String.duplicate("c", 40), %{"title" => "Elsewhere"})

      {:ok, promotion} = request(c, nil, tried)
      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert review.compare.url
      assert review.changes == nil

      # A candidate made from files names no build's commits either.
      assert {:ok, files} = Promotions.review(c.owner, c.promotion.id)
      assert files.changes == nil
    end

    # D-146 (#1037): a candidate made from a build carries it to production, with its name.
    @tag evidence: "D-146"
    test "carries the candidate's build to production", c do
      build =
        Repo.insert!(%Ehos.Builds.Build{
          application_id: c.application.id,
          image: @later,
          image_digest: "sha256:" <> String.duplicate("b", 64),
          manifest: File.read!(@v2),
          manifest_digest: "sha256:" <> String.duplicate("d", 64),
          bundle_digest: String.duplicate("e", 64),
          repository_id: 7,
          repository: "EmpoweredHouse/ledger",
          ref: "refs/heads/main",
          commit: String.duplicate("f", 40),
          event: "push",
          run_id: 81,
          run_attempt: 1,
          registered_by_id: c.developer.person.id,
          registered_at: DateTime.utc_now()
        })

      environment = ephemeral(c, "build-#{System.unique_integer([:positive])}")

      {:ok, deployment} =
        Deployments.deploy_build(c.developer, environment, "ledger", {:id, build.id})

      assert_received {:written, _spec}
      built = activated(deployment)

      {:ok, promotion} = request(c, nil, built)
      assert {:ok, %Promotion{deployment: production}} = Promotions.approve(c.owner, promotion.id)

      assert production.build_id == build.id
      assert production.source == built.source
      assert %{"kind" => "github_run", "run_id" => 81} = production.source
    end

    test "is refused to the requester and the candidate's deployer, with four eyes", c do
      bind_role(c.developer.person, "ehos.process_owner", {:application, c.application.id})

      assert Promotions.approve(c.developer, c.promotion.id) == {:error, :self_approval}
      assert state(c.promotion) == :requested
      assert [_refused] = events("promotion.approve", :refused)
    end

    test "is refused to a process owner bound only in the ephemeral environment (P-6)", c do
      approver = person_fixture()

      bind_role(
        approver,
        "ehos.process_owner",
        {:application, c.application.id, c.ephemeral.id}
      )

      assert Promotions.approve(Scope.for_person(approver), c.promotion.id) ==
               {:error, :forbidden}

      assert state(c.promotion) == :requested
    end

    # #689: refused once production moved on, it is told against the version at its request.
    test "once decided, is reviewed against the version in force when it was asked for", c do
      # Production moves on, as another promotion's deployment moves it (D-154).
      {:ok, _} = put_in_force(c.admin, first_version(c), c.production)
      assert {:ok, _} = Promotions.refuse(c.owner, c.promotion.id, "production moved on")

      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      assert review.in_force == first_version(c).digest
      assert review.authority == "unchanged"
      refute review.register.needed
    end

    test "is refused when what is in force in production changed since the request", c do
      # As another promotion's deployment changes it (D-154).
      {:ok, _} = put_in_force(c.admin, first_version(c), c.production)

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :changed}
      assert state(c.promotion) == :requested
    end

    # D-237: approval decides production's deployment without deploy/5's checks; a prefix
    # removed since the request stops it here, not as pods the cluster refuses.
    @tag evidence: "D-237"
    test "is refused when the installation no longer runs the image, and stays requested", c do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> ["quay.io/acme/"] end)

      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      refute review.approvable?

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :image_not_allowed}
      assert state(c.promotion) == :requested
      refute Repo.exists?(from d in Deployment, where: d.environment_id == ^c.production.id)

      assert [%Event{reason: "image_not_allowed", details: details}] =
               events("promotion.approve", :refused)

      assert Map.take(details, ["promotion_id", "image", "allowed_prefixes"]) == %{
               "promotion_id" => c.promotion.id,
               "image" => c.promotion.image,
               "allowed_prefixes" => ["quay.io/acme/"]
             }
    end

    test "is refused when production can no longer bind what it needs, and stays requested", c do
      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :unbound}
      assert state(c.promotion) == :requested
      refute Repo.exists?(from d in Deployment, where: d.environment_id == ^c.production.id)
    end

    test "withdraws the promotion when its candidate is no longer active", c do
      Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id),
        set: [state: :superseded]
      )

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :candidate_gone}
      assert state(c.promotion) == :withdrawn

      # The governance plane's decision, not the approver's, who may not deploy.
      assert [%Event{via: :governance, actor_id: nil}] = events("promotion.withdraw", :allowed)
    end

    test "is refused for the requester's sake when they may no longer deploy there", c do
      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.developer.person.id
      )

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :requester_cannot_deploy}
      assert state(c.promotion) == :requested
    end

    test "keeps production from being removed while it waits", c do
      assert Ehos.EnvironmentLifecycle.remove(c.admin, c.production, c.production.name) ==
               {:error, :in_use}

      assert [%Event{details: %{"named_by" => named_by}}] =
               events("environment.remove", :refused)

      assert "promotions" in named_by
    end

    test "of a decided promotion is refused", c do
      {:ok, _} = Promotions.refuse(c.owner, c.promotion.id, "not this week")

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :not_requested}
    end
  end

  describe "an approval that expands authority" do
    setup c, do: %{promotion: requested!(c)}

    test "waits for an approver who also holds ehos.application.register (P-6)", c do
      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :forbidden}
      assert state(c.promotion) == :requested

      assert [%Event{details: %{"needs" => "ehos.application.register"}}] =
               events("promotion.approve", :refused)

      bind_role(
        c.owner_person,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)
    end

    # #650: /promotions listed it as waiting for the process owner, who could not approve it.
    test "waits only for someone who may also register it there (D-119)", c do
      assert Promotions.waiting(c.owner) == []

      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      assert [%Promotion{}] = Promotions.waiting(c.owner)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)
    end

    # #689: once approved, the version in force is the promoted one; the review still says what
    # approving it changed, against the version in force when it was asked for.
    test "is reviewed, once approved, against what was in force when it was asked for", c do
      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)

      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      assert review.in_force == c.promotion.manifest_digest
      assert review.authority == "changed"
      assert review.described.capabilities != []
      assert review.diff.capabilities_added != []
    end
  end

  # D-135: production runs the candidate's offers already, and the candidate adds a host outside
  # the installation, which alone puts another authority in force there.
  describe "an approval that adds a host outside the installation (D-135)" do
    @describetag evidence: "D-135"

    setup c do
      {:ok, same, _} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, same, c.production)

      reaching =
        File.read!(@v2)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [%{"host" => "registry.example.org"}])

      {:ok, deployment} =
        Deployments.deploy(c.developer, c.ephemeral, @later, Jason.encode!(reaching))

      assert_received {:written, _spec}
      {:ok, promotion} = request(c, nil, activated(deployment))
      %{promotion: promotion}
    end

    test "waits for an approver who also holds ehos.application.register there", c do
      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      assert review.diff.egress_added == ["registry.example.org:443"]
      # D-141: the installation sends no mail here, so no host is its relay.
      assert review.mail_relay == []
      assert review.diff.capabilities_added == [] and review.diff.roles_added == []
      assert review.register.needed

      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :forbidden}

      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)
      assert_receive {:written, %{"egress" => [%{"host" => "registry.example.org"}]}}, 5_000

      assert [%Event{details: %{"egress" => ["registry.example.org:443"]}}] =
               events("promotion.approve", :allowed)
    end
  end

  # D-41 (#1918): the candidate starts to publish and subscribe to events, which alone puts another
  # authority in force there; once approved, production's EhosDeployment carries them.
  describe "an approval that adds events (D-41)" do
    @describetag evidence: "D-41"

    setup c do
      {:ok, same, _} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, same, c.production)

      eventful =
        File.read!(@v2)
        |> Jason.decode!()
        |> Map.put("schema", "ehos.manifest/v10")
        |> put_in(["offers", "publishes"], [
          %{
            "name" => "ledger.entry_recorded.v1",
            "fields" => [%{"name" => "entry_id", "type" => "id"}]
          }
        ])
        |> put_in(["needs", "subscribes"], [
          %{"name" => "billing.invoice_issued.v1", "consumers" => ["ledger.books:inbox:issued"]}
        ])

      {:ok, deployment} =
        Deployments.deploy(c.developer, c.ephemeral, @later, Jason.encode!(eventful))

      assert_received {:written, _spec}
      {:ok, promotion} = request(c, nil, activated(deployment))
      %{promotion: promotion}
    end

    test "waits for ehos.application.register, and production then carries the events", c do
      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      assert review.diff.publications_added == ["ledger.entry_recorded.v1"]
      assert review.diff.subscriptions_added == ["billing.invoice_issued.v1"]
      assert review.register.needed
      assert Promotions.approve(c.owner, c.promotion.id) == {:error, :forbidden}

      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)
      assert_receive {:written, written}, 5_000

      # D-226: and each engine consumer its grant's time, which Ehos.Deployments.GrantTimesTest holds.
      [%{"granted" => granted} = subscription] = written["subscribes"]
      assert Enum.map(granted, & &1["consumer"]) == subscription["consumers"]
      written = %{written | "subscribes" => [Map.delete(subscription, "granted")]}

      assert Map.take(written, ["publishes", "subscribes"]) == %{
               "publishes" => [%{"name" => "ledger.entry_recorded.v1", "fields" => ["entry_id"]}],
               "subscribes" => [
                 %{
                   "name" => "billing.invoice_issued.v1",
                   "consumers" => ["ledger.books:inbox:issued"]
                 }
               ]
             }

      assert [%Event{details: details}] = events("promotion.approve", :allowed)
      assert details["publishes"] == ["ledger.entry_recorded.v1"]
      assert details["subscribes"] == ["billing.invoice_issued.v1"]
    end
  end

  describe "a decided promotion's review" do
    # #689: production had a version of its own when it was asked for, which the review keeps
    # telling against once the promoted one is in force.
    test "says what approving it changed, against the version in force at the request", c do
      smaller =
        File.read!(@v2) |> Jason.decode!() |> update_in(["offers", "roles"], &Enum.drop(&1, -1))

      {:ok, before, _} = Applications.submit_manifest(c.admin, Jason.encode!(smaller))
      {:ok, _} = put_in_force(c.admin, before, c.production)
      promotion = requested!(c)

      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)

      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert review.authority == "changed"
      assert review.diff.roles_added != []
      refute review.register.needed
    end

    test "needs no one's register right once refused, though it would have changed authority",
         c do
      promotion = requested!(c)
      assert {:ok, _} = Promotions.refuse(c.owner, promotion.id, "not now")

      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert review.authority == "changed"
      refute review.register.needed
    end
  end

  describe "an approval that changes no authority" do
    # D-119: what is in force in production already grants what the candidate does.
    setup c do
      version = Repo.get!(Ehos.Applications.ManifestVersion, c.candidate.manifest_version_id)
      {:ok, _} = put_in_force(c.admin, version, c.production)
      %{promotion: requested!(c)}
    end

    test "waits for the process owner alone, who approves it", c do
      assert [%Promotion{id: id}] = Promotions.waiting(c.owner)
      assert id == c.promotion.id
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, c.promotion.id)
    end
  end

  describe "a candidate whose manifest EHOS no longer reads (#2263)" do
    test "refuses the request for the manifest's reasons, and asks for nothing", c do
      unreadable!(c.candidate)

      assert {:error, {:would_be_refused, [first | reasons]}} = request(c)
      assert first =~ "EHOS no longer reads the candidate's manifest"
      assert reasons != []
      assert Repo.all(Promotion) == []

      assert [%Event{details: %{"refusals" => [^first | _]}}] =
               events("promotion.request", :refused)
    end

    test "tells a caller who may not ask that, and nothing of the manifest", c do
      unreadable!(c.candidate)
      outsider = Scope.for_person(person_fixture())

      assert request(c, outsider) == {:error, :forbidden}
    end

    test "refuses the approval of a promotion asked for before, and keeps it waiting", c do
      promotion = requested!(c)
      unreadable!(c.candidate)

      assert {:error, {:would_be_refused, [first | _reasons]}} =
               Promotions.approve(c.owner, promotion.id)

      assert first =~ "EHOS no longer reads the candidate's manifest"
      assert state(promotion) == :requested

      assert [%Event{details: %{"refusals" => [^first | _]}}] =
               events("promotion.approve", :refused)
    end

    test "reviews it with the reasons, not approvable, and it can still be refused", c do
      promotion = requested!(c)
      unreadable!(c.candidate)

      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert [first | _reasons] = review.refusals
      assert first =~ "EHOS no longer reads the candidate's manifest"
      refute review.approvable?

      assert {:ok, %Promotion{state: :refused}} =
               Promotions.refuse(c.owner, promotion.id, "the manifest no longer reads")
    end
  end

  describe "a candidate whose manifest is an ehos.manifest/v1 (#2390)" do
    test "refuses the request: a deployment needs a v2 manifest or later", c do
      of_v1!(c, c.candidate)

      assert request(c) == {:error, {:would_be_refused, @v1_refused}}
      assert Repo.all(Promotion) == []
    end

    test "reviews a waiting one with the reason, not approvable, and it can still be refused",
         c do
      promotion = requested!(c)
      of_v1!(c, promotion)

      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert review.refusals == @v1_refused
      refute review.approvable?

      assert Promotions.approve(c.owner, promotion.id) ==
               {:error, {:would_be_refused, @v1_refused}}

      assert {:ok, %Promotion{state: :refused}} =
               Promotions.refuse(c.owner, promotion.id, "a v1 manifest")
    end
  end

  describe "a refusal and a withdrawal" do
    setup c, do: %{promotion: requested!(c)}

    test "a refusal keeps the approver's reason", c do
      assert {:ok, %Promotion{state: :refused, reason: "not this week"}} =
               Promotions.refuse(c.owner, c.promotion.id, "not this week")

      assert [_refused] = events("promotion.refuse", :allowed)
    end

    test "a refusal's reason is text of 1 to 1024 characters", c do
      assert Promotions.refuse(c.owner, c.promotion.id, String.duplicate("a", 1025)) ==
               {:error, :invalid_reason}

      assert Promotions.refuse(c.owner, c.promotion.id, nil) == {:error, :invalid_reason}
      assert Promotions.refuse(c.owner, c.promotion.id, "  ") == {:error, :invalid_reason}

      assert Promotions.refuse(c.owner, c.promotion.id, 42) == {:error, :invalid_reason}
      assert state(c.promotion) == :requested
    end

    test "a refusal needs ehos.release.approve", c do
      assert Promotions.refuse(c.developer, c.promotion.id, nil) == {:error, :forbidden}
    end

    test "the requester withdraws it; someone who may not deploy there may not", c do
      assert Promotions.withdraw(c.owner, c.promotion.id) == {:error, :forbidden}

      assert {:ok, %Promotion{state: :withdrawn, reason: "withdrawn by its requester"}} =
               Promotions.withdraw(c.developer, c.promotion.id)
    end

    test "a candidate superseded in its environment withdraws its promotion", c do
      _later = candidate(c, c.ephemeral, @later)

      assert Repo.reload!(c.candidate).state == :superseded
      assert state(c.promotion) == :withdrawn
    end
  end

  describe "an ephemeral environment taken down" do
    test "withdraws the promotions of its candidates, in its teardown (D-100)", c do
      promotion = requested!(c)

      mock_delete_environment_ok()
      mock_deployment_objects_none()
      mock_delete_deployment_ok()

      assert {:ok, _removed} =
               Ehos.EnvironmentLifecycle.remove(c.developer, c.ephemeral, c.ephemeral.name)

      assert %Promotion{state: :withdrawn, reason: "the candidate is no longer active"} =
               Repo.reload!(promotion)

      assert [%Event{details: %{"promotions_withdrawn" => [id]}}] =
               events("environment.remove", :allowed)

      assert id == promotion.id
    end

    test "deletes none of the graph documents its deployments carried (D-123)", c do
      environment = ephemeral(c, "graph-#{System.unique_integer([:positive])}")
      documented = candidate(c, environment, @later, graph_documents())

      mock_delete_environment_ok()
      mock_deployment_objects_none()
      mock_delete_deployment_ok()

      assert {:ok, _removed} =
               Ehos.EnvironmentLifecycle.remove(c.developer, environment, environment.name)

      assert [%{domain: "ledger"}] = Landscape.documents(documented)
      assert Repo.reload!(documented).graph_skipped_versions == [2]
    end
  end

  describe "a candidate that declares secrets" do
    test "is promoted with production's own values, never its environment's (FM-23)", c do
      stub_openbao()
      {:ok, v4, _} = Applications.submit_manifest(c.admin, Jason.encode!(declaring()))
      {:ok, _} = put_in_force(c.admin, v4, c.production)

      for where <- [{:environment, c.ephemeral.name}, {:environment, c.production.name}],
          do: {:ok, _} = Deployments.set_secret(c.admin, "ledger", where, "api_key", "a-value")

      {:ok, deployment} =
        Deployments.deploy(c.developer, c.ephemeral, @later, Jason.encode!(declaring()))

      assert_received {:written, %{"secrets" => [%{"path" => candidate_path}]}}
      assert candidate_path =~ c.ephemeral.name
      candidate = activated(deployment)

      {:ok, promotion} = request(c, c.developer, candidate)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)

      assert_received {:written, %{"environment" => environment, "secrets" => [secret]}}
      assert environment == c.production.name
      assert secret["path"] == "environments/#{c.production.name}/ledger/api_key"
    end

    # #559: setting a secret the candidate uses rotates it, a new deployment of the same image,
    # which is still its deployer's; the setter is the rotation's record's.
    test "rotated by someone else's setting is still its deployer's, who may not approve it", c do
      stub_openbao()
      {:ok, v4, _} = Applications.submit_manifest(c.admin, Jason.encode!(declaring()))
      {:ok, _} = put_in_force(c.admin, v4, c.production)

      for where <- [{:environment, c.ephemeral.name}, {:environment, c.production.name}],
          do: {:ok, _} = Deployments.set_secret(c.admin, "ledger", where, "api_key", "a-value")

      # A deploys the candidate.
      {:ok, deployment} =
        Deployments.deploy(c.developer, c.ephemeral, @later, Jason.encode!(declaring()))

      assert_received {:written, _spec}
      _candidate = activated(deployment)

      # B, who manages the application's secrets, sets the one it uses there, which rotates it.
      setter = person_fixture()
      bind_role(setter, "ehos.application_administrator", {:application, c.application.id})

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 Scope.for_person(setter),
                 "ledger",
                 {:environment, c.ephemeral.name},
                 "api_key",
                 "another-value"
               )

      assert rotated.deployed_by_id == c.developer.person.id
      assert [%Event{actor_id: actor}] = events("deployment.rotate", :allowed)
      assert actor == setter.id
      rotated = activated(written(rotated))

      # C asks for the rotated candidate's promotion, and A, a process owner too, may not approve.
      requester = person_fixture()
      bind_role(requester, "ehos.application_administrator", {:application, c.application.id})
      {:ok, promotion} = request(c, Scope.for_person(requester), rotated)
      bind_role(c.developer.person, "ehos.process_owner", {:application, c.application.id})

      assert {:ok, %{self: true, approvable?: false}} =
               Promotions.review(c.developer, promotion.id)

      assert Promotions.approve(c.developer, promotion.id) == {:error, :self_approval}
      assert state(promotion) == :requested
      assert Promotions.waiting(c.developer) == []
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
    end

    test "is approved only while OpenBao answers, and stays requested (FM-29)", c do
      stub_openbao()
      {:ok, v4, _} = Applications.submit_manifest(c.admin, Jason.encode!(declaring()))
      {:ok, _} = put_in_force(c.admin, v4, c.production)

      for where <- [{:environment, c.ephemeral.name}, {:environment, c.production.name}],
          do: {:ok, _} = Deployments.set_secret(c.admin, "ledger", where, "api_key", "a-value")

      {:ok, deployment} =
        Deployments.deploy(c.developer, c.ephemeral, @later, Jason.encode!(declaring()))

      {:ok, promotion} = request(c, c.developer, activated(deployment))
      stub_openbao_unavailable()

      # Someone who may not approve learns nothing of OpenBao, and asks nothing of it.
      stranger = Scope.for_person(person_fixture())
      assert Promotions.approve(stranger, promotion.id) == {:error, :forbidden}

      assert Promotions.approve(c.owner, promotion.id) == {:error, :secrets_unavailable}
      assert state(promotion) == :requested

      assert "promotion.approve"
             |> events(:refused)
             |> Enum.map(&String.to_existing_atom(&1.reason))
             |> Enum.sort() == [:forbidden, :secrets_unavailable]
    end
  end

  # ledger, as an ehos.manifest/v4 that declares the secret `api_key`.
  defp declaring do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v4", "ehos_yaml" => "ehos.yaml/v4"})
    |> put_in(["needs", "secrets"], [%{"name" => "api_key"}])
  end

  describe "the process owner" do
    test "holds ehos.release.approve alone, which an application administrator does not", c do
      assert Enum.sort(Ehos.Authority.roles()["ehos.process_owner"]) ==
               ["ehos.console.use", "ehos.release.approve"]

      refute "ehos.release.approve" in Ehos.Authority.roles()["ehos.application_administrator"]

      assert Ehos.RoleBindings.bind(
               c.developer,
               person_fixture().id,
               "ehos.process_owner",
               {:application, c.application.id}
             ) == {:error, :escalation}
    end

    # D-119: a process owner who also registers still hands the approval to nobody.
    test "with ehos.registrar beside it, binds no one", c do
      bind_role(c.owner_person, "ehos.registrar", {:application, c.application.id})

      assert Ehos.RoleBindings.bind(
               c.owner,
               person_fixture().id,
               "ehos.process_owner",
               {:application, c.application.id}
             ) == {:error, :forbidden}
    end
  end

  describe "a review and what waits" do
    setup c, do: %{promotion: requested!(c)}

    test "says what an approval binds to, and is refused to someone with nothing there", c do
      assert {:ok, review} = Promotions.review(c.owner, c.promotion.id)
      assert review.authority == "changed"
      assert review.register == %{needed: true, held: false}
      assert review.approve?
      refute review.withdraw?
      refute review.self

      assert Promotions.review(Scope.for_person(person_fixture()), c.promotion.id) ==
               {:error, :forbidden}

      assert [_refused] = events("promotion.read", :refused)
    end

    test "tells production's side only to someone who acts there", c do
      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)
      elsewhere = person_fixture()
      # Refused since #554, and made past the refusal: the reads hold without it.
      bind_role(elsewhere, "ehos.process_owner", {:application, c.application.id, c.ephemeral.id})

      assert {:ok, review} = Promotions.review(Scope.for_person(elsewhere), c.promotion.id)
      refute review.there?
      assert review.refusals == [] and review.diff == nil and review.in_force == nil
      assert review.requester_can_deploy == nil
      assert review.candidate_active
      refute review.approvable?

      Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id),
        set: [state: :superseded]
      )

      assert {:ok, %{candidate_active: false}} =
               Promotions.review(Scope.for_person(elsewhere), c.promotion.id)

      assert {:ok, %{there?: true, refusals: [_refusal]}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    test "is approvable only when the approval would be taken", c do
      # The authority changes, and the owner does not hold ehos.application.register.
      assert {:ok, %{approvable?: false, register: %{needed: true, held: false}}} =
               Promotions.review(c.owner, c.promotion.id)

      bind_role(
        c.owner_person,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      assert {:ok, %{approvable?: true}} = Promotions.review(c.owner, c.promotion.id)

      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)

      assert {:ok, %{approvable?: false, changed: false}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    test "is only of the application named, when one is", c do
      assert Promotions.review(c.owner, c.promotion.id, Ecto.UUID.generate()) ==
               {:error, :not_found}

      assert {:ok, _review} = Promotions.review(c.owner, c.promotion.id, c.application.id)
      assert Promotions.review(c.owner, %{"not" => "an id"}) == {:error, :not_found}
    end

    test "says nothing production would refuse of a decided one", c do
      {:ok, _} = Promotions.refuse(c.owner, c.promotion.id, "no")
      Repo.delete_all(from b in Binding, where: b.environment_id == ^c.production.id)
      assert {:ok, %{refusals: []}} = Promotions.review(c.owner, c.promotion.id)
    end

    test "waits for whoever may approve it, at the platform, the application or production", c do
      at_production = person_fixture()

      bind_role(
        at_production,
        "ehos.process_owner",
        {:application, c.application.id, c.production.id}
      )

      at_ephemeral = person_fixture()

      # Refused since #554, and made past the refusal: what waits holds without it.
      bind_role(
        at_ephemeral,
        "ehos.process_owner",
        {:application, c.application.id, c.ephemeral.id}
      )

      # The first promotion puts authority in force, so each also registers there (D-119).
      for {person, at} <- [
            {c.owner_person, {:application, c.application.id}},
            {at_production, {:application, c.application.id, c.production.id}}
          ],
          do: bind_role(person, "ehos.application_administrator", at)

      for scope <- [c.admin, c.owner, Scope.for_person(at_production)],
          do: assert([%Promotion{}] = Promotions.waiting(scope))

      assert Promotions.waiting(Scope.for_person(at_ephemeral)) == []
      assert Promotions.waiting(Scope.governance()) == []
    end

    test "does not wait for its own requester or deployer, with four eyes", c do
      bind_role(c.developer.person, "ehos.process_owner", {:application, c.application.id})

      bind_role(
        c.owner_person,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      assert Promotions.waiting(c.developer) == []
      assert [%Promotion{}] = Promotions.waiting(c.owner)
    end

    test "is withdrawn by someone else who may deploy there, saying in which capacity", c do
      deployer = person_fixture()

      bind_role(
        deployer,
        "ehos.application_administrator",
        {:application, c.application.id, c.production.id}
      )

      assert {:ok, %Promotion{reason: "withdrawn by someone who may deploy there"}} =
               Promotions.withdraw(Scope.for_person(deployer), c.promotion.id)
    end

    test "approved, decides a deployment the cluster may still refuse", c do
      bind_role(
        c.owner_person,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      mock_apply_deployment_forbidden_once()

      assert {:ok, %Promotion{state: :approved, deployment: %Deployment{state: :failed}}} =
               Promotions.approve(c.owner, c.promotion.id)
    end
  end

  describe "an overview" do
    test "lists the candidates with their addresses, and the promotions", c do
      promotion = requested!(c)

      assert {:ok, overview} = Promotions.overview(c.owner, "ledger")
      assert [%{deployment: %{id: candidate_id}, addresses: [address]}] = overview.candidates
      assert candidate_id == c.candidate.id
      assert address =~ c.ephemeral.name
      assert [%{promotion: %{id: id}, requested_by: by}] = overview.promotions
      assert id == promotion.id
      assert by == c.developer.person.email
      assert overview.four_eyes
    end

    test "is read by someone bound in one of its environments", c do
      reader = person_fixture()
      bind_role(reader, "ehos.process_owner", {:application, c.application.id, c.production.id})
      assert {:ok, _overview} = Promotions.overview(Scope.for_person(reader), "ledger")
    end

    test "is refused, and recorded, to someone who holds nothing in the application", _c do
      assert Promotions.overview(Scope.for_person(person_fixture()), "ledger") ==
               {:error, :forbidden}

      assert [_refused] = events("promotion.read", :refused)
    end
  end

  # D-146 (#1012): a promotion's review links to GitHub's comparison of production's deployment
  # with the candidate, from the commits GitHub's token named for each.
  describe "a review's comparison with production" do
    @describetag evidence: "D-146"

    @production_commit String.duplicate("1", 40)
    @candidate_commit String.duplicate("2", 40)
    @next_commit String.duplicate("3", 40)

    setup c do
      # Production runs the first candidate, promoted; a second candidate is asked for after it.
      {:ok, v2, _} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, v2, c.production)
      {:ok, first} = request(c)
      {:ok, %Promotion{deployment: running}} = Promotions.approve(c.owner, first.id)
      assert_received {:written, _spec}
      running = activated(running)

      next = candidate(c, ephemeral(c, "next-#{System.unique_integer([:positive])}"), @later)
      sourced(running, run("acme/office", @production_commit))
      sourced(next, run("acme/office", @candidate_commit))
      {:ok, promotion} = request(c, nil, next)

      %{running: running, next: next, promotion: promotion}
    end

    defp run(repository, commit),
      do: %{
        "kind" => "github_run",
        "repository" => repository,
        "ref" => "refs/heads/main",
        "commit" => commit,
        "run_id" => 7,
        "run_attempt" => 1
      }

    defp sourced(deployment, source),
      do:
        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
          set: [source: source]
        )

    test "keeps the deployment active in production when it is asked for", c do
      assert Repo.reload!(c.promotion).in_force_deployment_id == c.running.id
    end

    test "links the two commits GitHub's token named of one repository", c do
      assert {:ok, %{compare: compare}} = Promotions.review(c.owner, c.promotion.id)

      assert compare == %{
               url:
                 "https://github.com/acme/office/compare/#{@production_commit}...#{@candidate_commit}",
               missing: []
             }
    end

    test "says which side names no commit GitHub's token gave, and links nothing", c do
      sourced(c.next, %{"kind" => "stated", "commit" => @candidate_commit, "stated_by" => "a@b.c"})

      assert {:ok, %{compare: %{url: nil, missing: ["candidate"]}}} =
               Promotions.review(c.owner, c.promotion.id)

      sourced(c.running, nil)

      assert {:ok, %{compare: %{url: nil, missing: ["in_force", "candidate"]}}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    test "says two repositories are not compared", c do
      sourced(c.next, run("acme/ledger", @candidate_commit))

      assert {:ok, %{compare: %{url: nil, missing: ["same_repository"]}}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    test "is production's side, told to no one who does not act there", c do
      elsewhere = person_fixture()
      bind_role(elsewhere, "ehos.process_owner", {:application, c.application.id, c.ephemeral.id})

      assert {:ok, %{there?: false, compare: nil}} =
               Promotions.review(Scope.for_person(elsewhere), c.promotion.id)
    end

    test "once approved, compares with the deployment kept, not the one its approval made", c do
      assert {:ok, %Promotion{state: :approved, deployment: made}} =
               Promotions.approve(c.owner, c.promotion.id)

      assert_received {:written, _spec}
      # Production now runs the candidate's commit, which the kept deployment does not.
      assert activated(made).source["commit"] == @candidate_commit

      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, c.promotion.id)
      assert url =~ "/compare/#{@production_commit}...#{@candidate_commit}"
    end

    test "of one asked for before the deployment was kept, while it waits, compares with " <>
           "production now",
         c do
      Repo.update_all(from(p in Promotion, where: p.id == ^c.promotion.id),
        set: [in_force_deployment_id: nil]
      )

      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, c.promotion.id)
      assert url =~ "/compare/#{@production_commit}...#{@candidate_commit}"
    end

    test "of one decided before the deployment was kept, never compares it with itself", c do
      assert {:ok, %Promotion{deployment: made}} = Promotions.approve(c.owner, c.promotion.id)
      assert_received {:written, _spec}
      _running = activated(made)

      Repo.update_all(from(p in Promotion, where: p.id == ^c.promotion.id),
        set: [in_force_deployment_id: nil]
      )

      assert {:ok, %{compare: %{url: nil, missing: ["in_force_unknown"]}}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    test "of one asked for before the deployment was kept, once production moved, is unknown",
         c do
      Repo.update_all(from(p in Promotion, where: p.id == ^c.promotion.id),
        set: [in_force_deployment_id: nil]
      )

      # As another promotion's deployment moves it (D-154).
      {:ok, _} = put_in_force(c.admin, first_version(c), c.production)

      assert {:ok, %{changed: true, compare: %{url: nil, missing: ["in_force_unknown"]}}} =
               Promotions.review(c.owner, c.promotion.id)
    end

    # #1015: the version in force is already the promoted one while its deployment starts.
    test "asked for while a promoted deployment starts, keeps it, not the one it replaces", c do
      assert {:ok, %Promotion{state: :approved, deployment: made}} =
               Promotions.approve(c.owner, c.promotion.id)

      assert_received {:written, _spec}
      assert Repo.reload!(made).state == :activating

      other = candidate(c, ephemeral(c, "other-#{System.unique_integer([:positive])}"), @later)
      sourced(other, run("acme/office", @next_commit))
      {:ok, waiting} = request(c, nil, other)

      assert Repo.reload!(waiting).in_force_deployment_id == made.id
      # From the promoted candidate's commit, which it runs, never the one before it.
      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, waiting.id)
      assert url =~ "/compare/#{@candidate_commit}...#{@next_commit}"
    end

    test "asked for before a promoted deployment's objects are written, keeps it", c do
      assert {:ok, %Promotion{state: :approved, deployment: made}} =
               Promotions.approve(c.owner, c.promotion.id)

      assert_received {:written, _spec}
      # As it is between its decision and the write that moves it on.
      Repo.update_all(from(d in Deployment, where: d.id == ^made.id), set: [state: :pending])

      other = candidate(c, ephemeral(c, "other-#{System.unique_integer([:positive])}"), @later)
      sourced(other, run("acme/office", @next_commit))
      {:ok, waiting} = request(c, nil, other)

      assert Repo.reload!(waiting).in_force_deployment_id == made.id
      # From the promoted candidate's commit, which it runs, never the one before it.
      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, waiting.id)
      assert url =~ "/compare/#{@candidate_commit}...#{@next_commit}"
    end

    test "keeping a deployment that then failed, compares with what runs while it waits", c do
      assert {:ok, %Promotion{deployment: made}} = Promotions.approve(c.owner, c.promotion.id)
      assert_received {:written, _spec}

      other = candidate(c, ephemeral(c, "other-#{System.unique_integer([:positive])}"), @later)
      sourced(other, run("acme/office", @candidate_commit))
      {:ok, waiting} = request(c, nil, other)
      assert Repo.reload!(waiting).in_force_deployment_id == made.id

      # It never ran: production still runs the deployment it was to replace.
      Repo.update_all(from(d in Deployment, where: d.id == ^made.id), set: [state: :failed])

      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, waiting.id)
      assert url =~ "/compare/#{@production_commit}...#{@candidate_commit}"
    end

    # #1015: a version activated by hand before D-154 is in force with no deployment of its own;
    # production still runs the deployment it had, until its next deployment.
    test "asked for where a version activated by hand is in force, keeps the running deployment",
         c do
      _event = activated_by_hand(c.admin, first_version(c), c.production)
      other = candidate(c, ephemeral(c, "other-#{System.unique_integer([:positive])}"), @later)
      {:ok, waiting} = request(c, nil, other)

      assert Repo.reload!(waiting).in_force_deployment_id == c.running.id
    end

    test "asked for while nothing was active in production, compares with what runs while it waits",
         c do
      Repo.update_all(from(d in Deployment, where: d.id == ^c.running.id), set: [state: :failed])
      other = candidate(c, ephemeral(c, "other-#{System.unique_integer([:positive])}"), @later)
      sourced(other, run("acme/office", @candidate_commit))
      {:ok, waiting} = request(c, nil, other)
      assert Repo.reload!(waiting).in_force_deployment_id == nil

      assert {:ok, %{compare: %{url: nil, missing: ["in_force_unknown"]}}} =
               Promotions.review(c.owner, waiting.id)

      Repo.update_all(from(d in Deployment, where: d.id == ^c.running.id), set: [state: :active])
      assert {:ok, %{compare: %{url: url}}} = Promotions.review(c.owner, waiting.id)
      assert url =~ "/compare/#{@production_commit}...#{@candidate_commit}"
    end
  end

  describe "a review's comparison with nothing in production" do
    @describetag evidence: "D-146"

    test "is none, and the promotion keeps no deployment", c do
      promotion = requested!(c)
      assert Repo.reload!(promotion).in_force_deployment_id == nil
      assert {:ok, %{there?: true, compare: nil}} = Promotions.review(c.owner, promotion.id)
    end

    test "is none once production changed, though a deployment runs there now", c do
      promotion = requested!(c)
      {:ok, v2, _} = Applications.submit_manifest(c.admin, File.read!(@v2))
      # As another promotion's deployment changes it (D-154).
      {:ok, _} = put_in_force(c.admin, v2, c.production)
      other = candidate(c, ephemeral(c, "prod-#{System.unique_integer([:positive])}"), @later)

      # As if it ran in production: what runs there is not what the request was made against.
      Repo.update_all(from(d in Deployment, where: d.id == ^other.id),
        set: [environment_id: c.production.id]
      )

      assert {:ok, %{changed: true, compare: nil}} = Promotions.review(c.owner, promotion.id)
    end
  end

  defp first_version(c) do
    Repo.one!(
      from v in Ehos.Applications.ManifestVersion,
        where: v.application_id == ^c.application.id,
        order_by: v.inserted_at,
        limit: 1
    )
  end

  describe "an approval that opens to an assistant what production hides (D-214, #2041)" do
    @describetag evidence: "D-214"

    setup c do
      # Production runs v2, opening nothing to an assistant, so the authority stays the same.
      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      {:ok, %Promotion{deployment: first}} = Promotions.approve(c.owner, requested!(c).id)
      assert_received {:written, _spec}
      activated(first)

      approver = person_fixture()
      bind_role(approver, "ehos.process_owner", {:application, c.application.id})
      %{approver: Scope.for_person(approver)}
    end

    defp opening(c, %{} = document) do
      environment = ephemeral(c, "open-#{System.unique_integer([:positive])}")

      {:ok, deployment} =
        Deployments.deploy(c.developer, environment, @later, File.read!(@v2),
          assistant: Jason.encode!(document)
        )

      assert_received {:written, _spec}
      activated(deployment)
    end

    defp opening(c, capabilities), do: opening(c, Ehos.AssistantFixtures.document(capabilities))

    # Promoted by the process owner, who registers there, and seen running.
    defp in_production(c, candidate) do
      {:ok, promoted} = request(c, nil, candidate)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promoted.id)

      assert_received {:written, _spec}
      activated(approved.deployment)
    end

    test "waits for an approver who also holds ehos.application.register", c do
      candidate = opening(c, [{"ledger.flag_entry", "command"}])
      {:ok, promotion} = request(c, nil, candidate)

      assert {:ok, %{authority: "unchanged", register: %{needed: true, held: false}} = review} =
               Promotions.review(c.approver, promotion.id)

      assert review.diff.capabilities_opened == ["ledger.flag_entry"]
      refute review.approvable?
      assert Promotions.waiting(c.approver) == []

      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}

      assert [
               %Event{
                 details: %{
                   "needs" => "ehos.application.register",
                   "opens_to_assistants" => ["ledger.flag_entry"]
                 }
               }
             ] = events("promotion.approve", :refused)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promotion.id)

      production = Repo.get!(Deployment, approved.deployment_id)
      assert production.assistant_document_id == candidate.assistant_document_id

      assert Deployments.assistant_document_in_force(c.application.id, c.production.id) ==
               Ehos.AssistantFixtures.document([{"ledger.flag_entry", "command"}])
    end

    # D-214's Confirmation item on the review: production opens "Record an entry", listed, with a
    # confirmation and guidance; the candidate features it, drops the confirmation, rewrites the
    # guidance and leaves it to its domain, and opens "Flag an entry".
    test "lists each capability whose exposure, confirmation or guidance differs from production's",
         c do
      record = {"ledger.record_entry", "command"}
      flag = {"ledger.flag_entry", "command"}
      production = %{"guidance" => "Ask for the amount."}
      in_production(c, opening(c, Ehos.AssistantFixtures.document_with([{record, production}])))

      candidate =
        opening(
          c,
          Ehos.AssistantFixtures.document_with([
            {flag, %{"opened_by" => "domain"}},
            {record,
             %{
               "exposure" => "featured",
               "confirm" => false,
               "guidance" => "Ask for the amount and the account.",
               "opened_by" => "domain"
             }}
          ])
        )

      {:ok, promotion} = request(c, nil, candidate)
      assert {:ok, review} = Promotions.review(c.approver, promotion.id)

      assert review.assistants == [
               %{
                 capability: "ledger.flag_entry",
                 kind: "command",
                 label: "Do flag_entry",
                 from: %{exposure: "hidden", confirm: nil, guidance: nil, opened_by: nil},
                 to: %{exposure: "listed", confirm: true, guidance: nil, opened_by: "domain"}
               },
               %{
                 capability: "ledger.record_entry",
                 kind: "command",
                 label: "Do record_entry",
                 from: %{
                   exposure: "listed",
                   confirm: true,
                   guidance: "Ask for the amount.",
                   opened_by: "contract"
                 },
                 to: %{
                   exposure: "featured",
                   confirm: false,
                   guidance: "Ask for the amount and the account.",
                   opened_by: "domain"
                 }
               }
             ]

      assert review.diff.capabilities_opened == ["ledger.flag_entry"]
      assert review.register == %{needed: true, held: false}

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
      assert {:ok, %{assistants: nil}} = Promotions.review(c.approver, promotion.id)
    end

    test "lists a capability the candidate closes, and none whose only change is who opened it",
         c do
      record = {"ledger.record_entry", "command"}
      flag = {"ledger.flag_entry", "command"}

      in_production(
        c,
        opening(c, Ehos.AssistantFixtures.document_with([{flag, %{}}, {record, %{}}]))
      )

      candidate =
        opening(c, Ehos.AssistantFixtures.document_with([{record, %{"opened_by" => "domain"}}]))

      {:ok, promotion} = request(c, nil, candidate)

      assert {:ok, %{assistants: [closed], register: %{needed: false}}} =
               Promotions.review(c.approver, promotion.id)

      assert closed == %{
               capability: "ledger.flag_entry",
               kind: "command",
               label: "Do flag_entry",
               from: %{exposure: "listed", confirm: true, guidance: nil, opened_by: "contract"},
               to: %{exposure: "hidden", confirm: nil, guidance: nil, opened_by: nil}
             }
    end

    test "lists every capability production opens as closed by a candidate without a document",
         c do
      in_production(c, opening(c, [{"ledger.record_entry", "command"}]))

      without = candidate(c, ephemeral(c, "none-#{System.unique_integer([:positive])}"), @later)
      {:ok, promotion} = request(c, nil, without)

      assert {:ok, %{assistants: [closed], register: %{needed: false}} = review} =
               Promotions.review(c.approver, promotion.id)

      assert closed == %{
               capability: "ledger.record_entry",
               kind: "command",
               label: "Do record_entry",
               from: %{exposure: "listed", confirm: true, guidance: nil, opened_by: "contract"},
               to: %{exposure: "hidden", confirm: nil, guidance: nil, opened_by: nil}
             }

      assert review.diff.capabilities_opened == []
    end

    # #2053: production's deployment in force when it was asked for named the document its review
    # compared with; it failed, and the one before it, with the same version and another document,
    # is in force again.
    test "is refused as changed once production's document is another than its review's", c do
      flag = [{"ledger.flag_entry", "command"}]
      {:ok, earlier} = request(c, nil, opening(c, flag))
      {:ok, %Promotion{deployment: failing}} = Promotions.approve(c.owner, earlier.id)
      assert_received {:written, _spec}

      {:ok, promotion} = request(c, nil, opening(c, flag))

      assert {:ok, %{assistants: [], assistants_changed: false}} =
               Promotions.review(c.owner, promotion.id)

      Repo.update_all(from(d in Deployment, where: d.id == ^failing.id), set: [state: :failed])

      assert {:ok, %{assistants: [opened], assistants_changed: true} = review} =
               Promotions.review(c.owner, promotion.id)

      assert opened.capability == "ledger.flag_entry"
      refute review.approvable?

      assert {:error, :changed} = Promotions.approve(c.owner, promotion.id)
      assert state(promotion) == :requested

      assert [%Event{details: %{"assistant_document_changed" => true}}] =
               events("promotion.approve", :refused)

      # Asked for again, it is a request of its own, against the document in force now.
      assert {:ok, again} = request(c, nil, Repo.get!(Deployment, promotion.candidate_id))
      refute again.id == promotion.id
      assert {:ok, %{assistants_changed: false}} = Promotions.review(c.owner, again.id)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, again.id)
    end

    # #2466: production's document in force is the one its review compared with again, but a
    # deployment decided since, in force again if the newer one fails, hides what it opens.
    test "is refused as changed once a deployment decided since carries another document", c do
      flag = [{"ledger.flag_entry", "command"}]
      in_force = in_production(c, opening(c, flag))
      {:ok, promotion} = request(c, nil, opening(c, flag))

      # Production closes the capability, and opens it again, on the version in force.
      for {document, seconds} <- [{nil, 1}, {in_force.assistant_document_id, 2}] do
        in_force
        |> Ecto.put_meta(state: :built)
        |> Map.merge(%{
          id: nil,
          assistant_document_id: document,
          inserted_at: DateTime.add(in_force.inserted_at, seconds)
        })
        |> Repo.insert!()
      end

      # #2490: the review, the waiting list and a new request say so before the approval does.
      assert {:ok, %{assistants_changed: true} = review} =
               Promotions.review(c.owner, promotion.id)

      refute review.approvable?

      assert {:ok, %{waiting: [%{promotion: %{id: id}, stale: true}]}} =
               Promotions.overview(c.owner, "ledger")

      assert id == promotion.id

      assert {:error, :changed} = Promotions.approve(c.owner, promotion.id)
      assert state(promotion) == :requested

      assert [%Event{details: %{"assistant_document_changed" => true}}] =
               events("promotion.approve", :refused)

      assert {:ok, again} = request(c, nil, Repo.get!(Deployment, promotion.candidate_id))
      refute again.id == promotion.id
    end

    # #2053: a version in force with no deployment pending, starting or active then is no document,
    # and one in force since moved it.
    test "binds a request made while no deployment ran in production to no document", c do
      asked = %Promotion{
        application_id: c.application.id,
        environment_id: c.production.id,
        in_force_deployment_id: nil
      }

      refute Lookup.assistant_moved?(asked)
      in_production(c, opening(c, [{"ledger.flag_entry", "command"}]))
      assert Lookup.assistant_moved?(asked)
    end

    test "is not read without the deployment in force when it was asked for" do
      unread = %Promotion{in_force_deployment_id: Ecto.UUID.generate()}

      assert_raise ArgumentError, fn -> Lookup.assistant_shown(unread) end
    end

    # #2049: the document ids say it opens nothing, so neither document is read.
    test "reads no document for what waits when the candidate's is production's", c do
      flag = [{"ledger.flag_entry", "command"}]
      in_production(c, opening(c, flag))
      {:ok, promotion} = request(c, nil, opening(c, flag))

      {waiting, sources} = queries(fn -> Promotions.waiting(c.approver) end)

      assert Enum.map(waiting, & &1.id) == [promotion.id]
      refute "assistant_documents" in sources
    end

    # #2154: a review is read again on each event of the application, so it reads each document
    # once, and none whose id is production's.
    test "reads production's document and the candidate's once each, and none when they are one",
         c do
      flag = [{"ledger.flag_entry", "command"}]
      in_force = opening(c, flag)
      in_production(c, in_force)

      {:ok, wider} = request(c, nil, opening(c, flag ++ [{"ledger.record_entry", "command"}]))
      {{:ok, _review}, sources} = queries(fn -> Promotions.review(c.approver, wider.id) end)
      assert Enum.count(sources, &(&1 == "assistant_documents")) == 2

      {:ok, same} = request(c, nil, in_force)
      {{:ok, _review}, sources} = queries(fn -> Promotions.review(c.approver, same.id) end)
      refute "assistant_documents" in sources
    end

    # A newer deployment is starting in production, and the one before it is in force again if it
    # fails: the candidate's document is read once all the same.
    test "reads the candidate's document once when an earlier deployment may be in force", c do
      {:ok, starting} = request(c, nil, opening(c, [{"ledger.record_entry", "command"}]))
      {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, starting.id)
      assert_received {:written, _spec}

      {:ok, promotion} = request(c, nil, opening(c, [{"ledger.flag_entry", "command"}]))
      {{:ok, review}, sources} = queries(fn -> Promotions.review(c.owner, promotion.id) end)

      assert review.diff.capabilities_opened == ["ledger.flag_entry"]
      assert Enum.count(sources, &(&1 == "assistant_documents")) == 2
    end

    # #2246: production's newest deployment, still starting, opens what the candidate opens, and the
    # one in force before it, in force again if it fails, hides it. The list of changes compares
    # with the newest, so the review names what needs the right to register apart.
    test "names what only an earlier deployment that may be in force again hides", c do
      flag = [{"ledger.flag_entry", "command"}]
      {:ok, earlier} = request(c, nil, opening(c, flag))
      {:ok, %Promotion{}} = Promotions.approve(c.owner, earlier.id)
      assert_received {:written, _spec}

      {:ok, promotion} = request(c, nil, opening(c, flag))

      assert {:ok, review} = Promotions.review(c.approver, promotion.id)

      assert {review.assistants, review.assistants_opened_earlier, review.register} ==
               {[], ["ledger.flag_entry"], %{needed: true, held: false}}

      # Production's side, which only a person who acts there reads.
      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.application.id, c.ephemeral.id}
      )

      assert {:ok, unseen} = Promotions.review(Scope.for_person(tester), promotion.id)
      assert {unseen.assistants, unseen.assistants_opened_earlier} == {nil, []}
    end

    test "needs no more than the approval when it opens nothing production hides", c do
      candidate = opening(c, [])
      {:ok, promotion} = request(c, nil, candidate)

      assert {:ok, %{register: %{needed: false}}} = Promotions.review(c.approver, promotion.id)
      assert [%Promotion{}] = Promotions.waiting(c.approver)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, promotion.id)
    end
  end

  # The tables read by the queries the test's own process makes while `fun` runs.
  defp queries(fun) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ehos, :repo, :query], &__MODULE__.query/4, {self(), id})

    try do
      {fun.(), sources(id, [])}
    after
      :telemetry.detach(id)
    end
  end

  @doc false
  def query(_event, _measurements, metadata, {test, id}) do
    if self() == test, do: send(test, {id, metadata.source})
  end

  defp sources(id, read) do
    receive do
      {^id, source} -> sources(id, [source | read])
    after
      0 -> read
    end
  end

  defp mock_apply_deployment_reported do
    test = self()

    stub(ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)
  end

  defp mock_apply_deployment_forbidden_once,
    do: expect(ClusterMock, :apply_deployment, fn _spec -> {:error, :forbidden} end)

  defp mock_deployment_objects_none,
    do: stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

  describe "an export document (D-EI)" do
    @describetag evidence: "D-EI"

    setup c do
      # Production runs v2 with no export document.
      bind_role(
        c.owner_person,
        "ehos.registrar",
        {:application, c.application.id, c.production.id}
      )

      {:ok, %Promotion{deployment: first}} = Promotions.approve(c.owner, requested!(c).id)
      assert_received {:written, _spec}
      activated(first)

      # A process owner who does not register there.
      approver = person_fixture()
      bind_role(approver, "ehos.process_owner", {:application, c.application.id})
      %{approver: Scope.for_person(approver)}
    end

    defp exporting(c, bytes, environment \\ nil) do
      environment =
        environment || ephemeral(c, "export-#{System.unique_integer([:positive])}")

      {:ok, deployment} =
        Deployments.deploy(c.developer, environment, @later, File.read!(@v2), ei_export: bytes)

      assert_received {:written, _spec}
      activated(deployment)
    end

    test "is carried from the candidate to production", c do
      candidate = exporting(c, Ehos.EiExportFixtures.export_bytes())
      {:ok, promotion} = request(c, nil, candidate)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promotion.id)

      assert_received {:written, _spec}
      production = Repo.get!(Deployment, approved.deployment_id)

      assert {production.ei_export_document_id, production.ei_export_refusal} ==
               {candidate.ei_export_document_id, nil}

      assert Ehos.EiExport.document(production.ei_export_document_id) ==
               Ehos.EiExportFixtures.export_document()
    end

    test "carries the reasons the candidate's document was refused, so production's is paused",
         c do
      refused = Ehos.EiExportFixtures.export_document(%{"application" => "orders"})
      candidate = exporting(c, Ehos.EiExportFixtures.export_bytes(refused))
      assert [_ | _] = candidate.ei_export_refusal
      {:ok, promotion} = request(c, nil, candidate)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promotion.id)

      assert_received {:written, _spec}
      production = Repo.get!(Deployment, approved.deployment_id)

      assert {production.ei_export_document_id, production.ei_export_refusal} ==
               {nil, candidate.ei_export_refusal}
    end

    # Production's deployment in force when it was asked for carried the document; it failed, and
    # the one before it, with the same version and none, is in force again.
    test "is refused as changed once production's document is another than its request's", c do
      bytes = Ehos.EiExportFixtures.export_bytes()
      {:ok, earlier} = request(c, nil, exporting(c, bytes))
      {:ok, %Promotion{deployment: failing}} = Promotions.approve(c.owner, earlier.id)
      assert_received {:written, _spec}

      {:ok, promotion} = request(c, nil, exporting(c, bytes))
      refute Lookup.ei_export_moved?(Repo.preload(promotion, :in_force_deployment))

      Repo.update_all(from(d in Deployment, where: d.id == ^failing.id), set: [state: :failed])
      assert Lookup.ei_export_moved?(Repo.preload(promotion, :in_force_deployment))

      assert {:error, :changed} = Promotions.approve(c.owner, promotion.id)
      assert state(promotion) == :requested

      assert [%Event{details: %{"ei_export_document_changed" => true} = details}] =
               events("promotion.approve", :refused)

      # What a person reads of the refusal names what changed, not the version.
      assert Promotions.summary(:changed) =~ "export document"

      assert Refusal.sentence(
               "changed",
               details,
               %{"application" => "ledger", "environment" => "production"}
             ) == "what ledger lets out to recipients in production changed after it was shown"

      assert {:ok, %{ei_export: %{changed: true}, approvable?: false}} =
               Promotions.review(c.owner, promotion.id)
    end

    # Promoted by the process owner, who registers there, and seen running.
    defp exported_in_production(c, document, environment \\ nil) do
      bytes = Ehos.EiExportFixtures.export_bytes(document)
      promoted_to_production(c, exporting(c, bytes, environment))
    end

    defp promoted_to_production(c, candidate) do
      {:ok, promoted} = request(c, nil, candidate)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promoted.id)

      assert_received {:written, _spec}
      activated(approved.deployment)
    end

    defp failed_in_production(c, document) do
      promotion = promoting(c, document)

      assert {:ok, %Promotion{deployment: deployment}} =
               Promotions.approve(c.owner, promotion.id)

      assert_received {:written, _spec}
      failed(deployment)
    end

    defp failed(deployment), do: state(deployment, :failed)

    defp state(%Deployment{id: id}, state),
      do: Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [state: state])

    defp with_email(personal, exit \\ "plain") do
      marker = if exit == "pseudonym", do: %{"x-ehos-pseudonym" => "untyped:id"}, else: %{}

      email =
        Ehos.EiExportFixtures.field(
          "email",
          Ehos.EiExportFixtures.leaf("string", "string", marker),
          exit,
          %{"personal_allowed" => personal}
        )

      update_in(
        Ehos.EiExportFixtures.export_document(),
        ["views", Access.at(0), "fields"],
        &(&1 ++ [email])
      )
    end

    defp promoting(c, document) do
      {:ok, promotion} =
        request(c, nil, exporting(c, Ehos.EiExportFixtures.export_bytes(document)))

      promotion
    end

    test "the review shows what the candidate starts and stops letting out, while it waits", c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())

      refused =
        update_in(
          with_email(false),
          ["views", Access.at(1)],
          &%{&1 | "exportable" => false, "because" => "refused", "fields" => []}
        )

      promotion = promoting(c, refused)

      assert {:ok, %{ei_export: ei_export, register: %{needed: false}} = review} =
               Promotions.review(c.approver, promotion.id)

      assert review.approvable?

      assert %{
               from: %{state: "exported", reasons: []},
               to: %{state: "exported", reasons: []},
               description: %{from: true, to: true},
               changed: false,
               widens: false
             } = ei_export

      assert [
               %{
                 view: "entries",
                 change: "changes",
                 fields: [%{field: "email", path: [], change: "starts", widens: false}]
               },
               %{
                 view: "accounts",
                 change: "stops",
                 fields: [
                   %{field: "account_id", change: "stops", from: "plain", to: nil},
                   %{field: "name", change: "stops", from: "plain", to: nil}
                 ],
                 document: %{from: true, to: false}
               }
             ] = ei_export.views

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, promotion.id)
      assert_received {:written, _spec}
      assert {:ok, %{ei_export: nil}} = Promotions.review(c.approver, promotion.id)
    end

    test "the review shows a paused candidate, whose views each stop, and the description with them",
         c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())

      promotion =
        promoting(c, Ehos.EiExportFixtures.export_document(%{"application" => "orders"}))

      assert {:ok, %{ei_export: ei_export}} = Promotions.review(c.approver, promotion.id)
      assert %{from: %{state: "exported"}, to: %{state: "paused", reasons: [_ | _]}} = ei_export
      assert ei_export.description == %{from: true, to: false}

      assert Enum.map(ei_export.views, &{&1.view, &1.change}) == [
               {"entries", "stops"},
               {"accounts", "stops"}
             ]
    end

    test "one that starts to let out a field marked personal waits for an approver who also holds ehos.application.register",
         c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())
      promotion = promoting(c, with_email(true))

      assert {:ok, %{register: %{needed: true, held: false}, ei_export: %{widens: true}} = review} =
               Promotions.review(c.approver, promotion.id)

      refute review.approvable?
      # It waits only for whoever may also register it, so its mail goes to them alone.
      assert Promotions.waiting(c.approver) == []
      assert [%Promotion{id: id}] = Promotions.waiting(c.owner)
      assert id == promotion.id
      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}

      assert [
               %Event{
                 details: %{
                   "needs" => "ehos.application.register",
                   "exports_personal" => ["entries.email"]
                 }
               }
             ] = events("promotion.approve", :refused)

      assert {:ok, %Promotion{state: :approved} = approved} =
               Promotions.approve(c.owner, promotion.id)

      assert_received {:written, _spec}

      assert [%Event{details: %{"exports_personal" => ["entries.email"]}}] =
               Enum.filter(
                 events("promotion.approve", :allowed),
                 &(&1.details["promotion_id"] == approved.id)
               )
    end

    test "one that lets out as it is a personal value that production lets out as a pseudonym widens",
         c do
      exported_in_production(c, with_email(true, "pseudonym"))
      promotion = promoting(c, with_email(true))

      assert {:ok, %{register: %{needed: true}, ei_export: %{widens: true} = ei_export}} =
               Promotions.review(c.approver, promotion.id)

      assert [%{fields: [%{field: "email", change: "exit", to: "plain", widens: true}]}] =
               ei_export.views

      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}

      assert [%Event{details: %{"exports_personal" => ["entries.email"]}}] =
               events("promotion.approve", :refused)
    end

    # The contracts no longer say that a member is a person: nothing marks the identifier, which
    # leaves as it is from the view `name`.
    defp member_named(name \\ "entries") do
      Ehos.EiExportFixtures.export_document()
      |> update_in(["entities", Access.at(0)], &%{&1 | "person" => false, "subject" => nil})
      |> update_in(["views", Access.at(0)], &%{&1 | "name" => name, "read_model" => name})
      |> update_in(["views", Access.at(0), "fields", Access.at(1)], fn member ->
        schema = Map.delete(member["schema"], "x-ehos-pseudonym")
        %{member | "exit" => "plain", "schema" => schema}
      end)
    end

    # Refused to a process owner without the right, for whom it does not wait, and approved by the
    # one who holds it, with the field in each record.
    defp assert_widens(c, promotion, field) do
      assert {:ok, %{register: %{needed: true}, ei_export: %{widens: true} = ei_export}} =
               Promotions.review(c.approver, promotion.id)

      assert [{^field, "exit", "pseudonym", "plain"}] =
               for(
                 view <- ei_export.views,
                 value <- view.fields,
                 value.widens,
                 do: {view.view <> "." <> value.field, value.change, value.from, value.to}
               )

      assert Promotions.waiting(c.approver) == []
      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}
      assert state(promotion) == :requested

      assert [%Event{details: %{"exports_personal" => [^field]}}] =
               events("promotion.approve", :refused)

      assert [%Promotion{}] = Promotions.waiting(c.owner)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
      assert_received {:written, _spec}

      assert [[^field]] =
               for(
                 %Event{details: %{"exports_personal" => fields}} <-
                   events("promotion.approve", :allowed),
                 do: fields
               )
    end

    test "an identifier that was a pseudonym widens after a deployment whose export was refused",
         c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())

      refused = Ehos.EiExportFixtures.export_document(%{"application" => "orders"})
      exported_in_production(c, refused, c.ephemeral)
      promotion = promoting(c, member_named())

      assert {:ok, %{ei_export: %{from: %{state: "paused"}}}} =
               Promotions.review(c.approver, promotion.id)

      assert_widens(c, promotion, "entries.member_id")
    end

    test "an identifier that was a pseudonym widens after a deployment with no export document",
         c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())
      promoted_to_production(c, c.candidate)

      assert_widens(c, promoting(c, member_named()), "entries.member_id")
    end

    # Recipients read by a deployment from its approval on, so also by one that then fails.
    test "an identifier that was a pseudonym widens after a deployment that failed", c do
      failed_in_production(c, Ehos.EiExportFixtures.export_document())
      assert_widens(c, promoting(c, member_named()), "entries.member_id")
    end

    test "an identifier widens beside production's document, which did not have it, too", c do
      without =
        update_in(member_named(), ["views", Access.at(0), "fields"], fn fields ->
          Enum.reject(fields, &(&1["name"] == "member_id"))
        end)

      exported_in_production(c, without, c.ephemeral)
      failed_in_production(c, Ehos.EiExportFixtures.export_document())
      assert_widens(c, promoting(c, member_named()), "entries.member_id")
    end

    # The approval reads it again, so a deployment that activates meanwhile must not put a document
    # on the list, and one that fails must not take one off it.
    test "what recipients hold is told by the last activation and the deployments after it", c do
      let_out = fn ->
        pair = {c.application.id, c.production.id}
        # The candidate's environment has a document too, and is asked for of another application.
        elsewhere = {Ecto.UUID.generate(), c.ephemeral.id}

        case Deployments.ei_exports_let_out([pair, elsewhere]) do
          %{^pair => ids} = pairs when map_size(pairs) == 1 -> Enum.sort(ids)
          none -> none
        end
      end

      # The setup's deployment had no document, and so has the environment no pair.
      assert let_out.() == %{}
      document = Ehos.EiExportFixtures.export_document()
      first = exported_in_production(c, document, c.ephemeral)
      assert let_out.() == [first.ei_export_document_id]

      waiting = promoting(c, member_named("entries_2"))

      assert {:ok, %Promotion{deployment: second}} =
               Promotions.approve(c.owner, waiting.id)

      assert_received {:written, _spec}
      bare = candidate(c, ephemeral(c, "bare"))
      {:ok, none} = request(c, nil, bare)

      assert {:ok, %Promotion{deployment: third}} = Promotions.approve(c.owner, none.id)
      assert_received {:written, _spec}

      # The second is not active yet: both count.
      both = Enum.sort([first.ei_export_document_id, second.ei_export_document_id])
      assert let_out.() == both

      failed(second)
      assert let_out.() == both

      # Active, and then replaced by the third, it is the last.
      state(second, :activating)
      activated(second)
      assert let_out.() == [second.ei_export_document_id]
      activated(third)
      assert let_out.() == [second.ei_export_document_id]
    end

    test "an identifier that is a pseudonym widens from a view of another name", c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())
      assert_widens(c, promoting(c, member_named("entries_2")), "entries_2.member_id")
    end

    test "an identifier that is a pseudonym widens from a new view beside the one that has it",
         c do
      exported_in_production(c, Ehos.EiExportFixtures.export_document())
      %{"views" => [entries | others]} = document = member_named()
      beside = %{entries | "name" => "entries_2", "read_model" => "entries_2"}

      without =
        update_in(entries, ["fields"], fn fields ->
          Enum.reject(fields, &(&1["name"] == "member_id"))
        end)

      candidate = %{document | "views" => [without, beside | others]}
      assert_widens(c, promoting(c, candidate), "entries_2.member_id")
    end

    test "one whose list of words becomes personal text under the same name widens", c do
      reason = &Ehos.EiExportFixtures.field("reason", &1, "plain", %{"personal_allowed" => &2})
      words = %{"enum" => ["lost", "stolen"]}
      listed = reason.(Ehos.EiExportFixtures.leaf("string", "enum", words), false)
      text = %{"x-ehos-contract-text" => true}
      written = reason.(Ehos.EiExportFixtures.leaf("string", "string", text), true)

      with_reason = fn field ->
        update_in(
          Ehos.EiExportFixtures.export_document(),
          ["views", Access.at(0), "fields"],
          &(&1 ++ [field])
        )
      end

      exported_in_production(c, with_reason.(listed))
      promotion = promoting(c, with_reason.(written))

      assert {:ok, %{register: %{needed: true}, ei_export: %{widens: true} = ei_export}} =
               Promotions.review(c.approver, promotion.id)

      assert [%{fields: [%{change: "stops"}, %{change: "starts", free_text: true, widens: true}]}] =
               ei_export.views

      assert Promotions.waiting(c.approver) == []
      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}

      assert [%Event{details: %{"exports_personal" => ["entries.reason"]}}] =
               events("promotion.approve", :refused)

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
      assert_received {:written, _spec}
    end

    test "one that lets out the fields marked personal that production lets out needs no other right",
         c do
      exported_in_production(c, with_email(true))
      promotion = promoting(c, with_email(true))

      assert {:ok, %{register: %{needed: false}, ei_export: %{widens: false, views: []}}} =
               Promotions.review(c.approver, promotion.id)

      assert [%Promotion{}] = Promotions.waiting(c.approver)
      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, promotion.id)
      assert_received {:written, _spec}
    end

    test "one that starts to let out a field marked personal where production's export is paused widens too",
         c do
      exported_in_production(
        c,
        Ehos.EiExportFixtures.export_document(%{"application" => "orders"})
      )

      promotion = promoting(c, with_email(true))

      assert {:ok, %{ei_export: %{from: %{state: "paused"}, widens: true}}} =
               Promotions.review(c.approver, promotion.id)

      assert Promotions.approve(c.approver, promotion.id) == {:error, :forbidden}
    end
  end

  defp mock_delete_deployment_ok, do: stub(ClusterMock, :delete_deployment, fn _name -> :ok end)

  defp mock_delete_environment_ok,
    do: stub(Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
end

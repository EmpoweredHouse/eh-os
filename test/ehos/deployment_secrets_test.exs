defmodule Ehos.DeploymentSecretsTest do
  # D-99, #503: a deployment resolves each secret its ehos.yaml declares where it is deployed, the
  # environment's value, then its template's default, and carries each as a path and a version,
  # never a value; it is refused, and the refusal recorded, while one resolves to nothing (as
  # FM-28 refuses a need that cannot be bound), or while OpenBao does not answer (FM-29).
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
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments.Templates
  alias Ehos.Landscape
  alias Ehos.Secrets

  @moduletag evidence: "D-99"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @value "a-value-no-deployment-carries"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = put_in_force(admin, version, target)

    stub_openbao()
    mock_apply_application_ok()
    mock_apply_deployment_reported()

    %{admin: admin, target: target}
  end

  # ledger, as an ehos.manifest/v4 that declares `secrets`.
  defp declaring(secrets) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v4", "ehos_yaml" => "ehos.yaml/v4"})
    |> put_in(["needs", "secrets"], secrets)
  end

  defp deploy(scope, environment, document),
    do: Deployments.deploy(scope, environment, @image, Jason.encode!(document))

  defp set(c, where, name, times \\ 1) do
    for _ <- 1..times,
        do: {:ok, _} = Deployments.set_secret(c.admin, "ledger", where, name, @value)

    :ok
  end

  defp refusals(reason) do
    Repo.all(
      from e in Event,
        where:
          e.action == "deployment.deploy" and e.outcome == :refused and
            e.reason == ^reason
    )
  end

  # An ephemeral environment of ledger's, made from the template `template`.
  defp ephemeral(c, template, name) do
    {:ok, _} =
      Ehos.Resources.bind_template(c.admin, template, resource_fixture(serves: :non_production))

    mock_environment_status_not_found()
    mock_apply_environment_ok()

    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => name,
        "application" => "ledger",
        "template" => template.name
      })

    environment
  end

  describe "a deployment that declares secrets" do
    test "carries each as the environment's path and newest version, sorted, never a value", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password", 2)
      :ok = set(c, {:environment, c.target.name}, "api_key")

      assert {:ok, deployment} =
               deploy(
                 c.admin,
                 c.target,
                 declaring([%{"name" => "smtp_password"}, %{"name" => "api_key"}])
               )

      assert_received {:deployment, written}

      for secret <- written["secrets"],
          do: assert({:ok, _id} = Ecto.UUID.cast(secret["versionId"]))

      assert Enum.map(written["secrets"], &Map.delete(&1, "versionId")) == [
               %{
                 "name" => "api_key",
                 "path" => "environments/#{c.target.name}/ledger/api_key",
                 "version" => 1,
                 "pinned" => false
               },
               %{
                 "name" => "smtp_password",
                 "path" => "environments/#{c.target.name}/ledger/smtp_password",
                 "version" => 2,
                 "pinned" => false
               }
             ]

      assert deployment.spec["secrets"] == written["secrets"]
      refute inspect(written) =~ @value
    end

    test "is given a pinned version while EHOS keeps it, and refused once it does not (FM-25)",
         c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password", 3)

      assert {:ok, deployment} =
               deploy(
                 c.admin,
                 c.target,
                 declaring([%{"name" => "smtp_password", "version" => 2}])
               )

      assert [%{"version" => 2, "pinned" => true}] = deployment.spec["secrets"]

      assert deploy(
               c.admin,
               c.target,
               declaring([%{"name" => "smtp_password", "version" => 7}])
             ) == {:error, :secret_unresolved}
    end

    test "is refused, and the refusal recorded, while a secret has no value there", c do
      :ok = set(c, {:environment, c.target.name}, "api_key")
      before = Repo.aggregate(Deployment, :count)

      assert deploy(
               c.admin,
               c.target,
               declaring([%{"name" => "api_key"}, %{"name" => "smtp_password"}])
             ) == {:error, :secret_unresolved}

      assert [event] = refusals("secret_unresolved")
      assert event.details["secrets"] == ["smtp_password"]
      assert Repo.aggregate(Deployment, :count) == before
      refute_received {:deployment, _spec}
    end

    test "is refused while OpenBao does not answer, before anything is decided (FM-29)", c do
      :ok = set(c, {:environment, c.target.name}, "api_key")
      stub_openbao_unavailable()

      assert deploy(c.admin, c.target, declaring([%{"name" => "api_key"}])) ==
               {:error, :secrets_unavailable}

      assert [_event] = refusals("secrets_unavailable")
    end

    # D-135: a refusal before the decision names the hosts the manifest asked for, as the decision
    # would have.
    @tag evidence: "D-135"
    test "refused while OpenBao does not answer, names the hosts outside the installation", c do
      :ok = set(c, {:environment, c.target.name}, "api_key")
      stub_openbao_unavailable()

      reaching =
        [%{"name" => "api_key"}]
        |> declaring()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [%{"host" => "registry.example.org"}])

      assert deploy(c.admin, c.target, reaching) == {:error, :secrets_unavailable}
      assert [event] = refusals("secrets_unavailable")
      assert event.details["egress"] == ["registry.example.org:443"]
    end

    test "does not ask OpenBao when it declares none", c do
      stub_openbao_unasked()
      assert {:ok, deployment} = deploy(c.admin, c.target, declaring([]))
      refute Map.has_key?(deployment.spec, "secrets")
    end

    test "is shown in its preview what would refuse it", c do
      assert {:ok, preview} =
               Deployments.preview(
                 c.admin,
                 c.target,
                 Jason.encode!(declaring([%{"name" => "smtp_password"}]))
               )

      assert Enum.any?(preview.refusals, &(&1 =~ "needs.secrets: smtp_password has no value"))
    end

    test "keeps its secrets from deletion while it may be in force (D-103)", c do
      :ok = set(c, {:environment, c.target.name}, "api_key")

      assert {:ok, deployment} =
               deploy(c.admin, c.target, declaring([%{"name" => "api_key"}]))

      assert {:error, {:in_use, [id]}} =
               Deployments.delete_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "api_key"
               )

      assert id == deployment.id
    end
  end

  describe "an ephemeral environment's deployment" do
    test "resolves to its own value, then to its template's default (D-98)", c do
      {:ok, template} = Templates.create(c.admin, %{"name" => "sandbox"})
      environment = ephemeral(c, template, "ledger-pr-1")
      :ok = set(c, {:template, "sandbox"}, "smtp_password")
      :ok = set(c, {:template, "sandbox"}, "api_key")
      :ok = set(c, {:environment, "ledger-pr-1"}, "api_key", 2)

      assert {:ok, deployment} =
               deploy(
                 c.admin,
                 environment,
                 declaring([%{"name" => "smtp_password"}, %{"name" => "api_key"}])
               )

      assert [
               %{
                 "name" => "api_key",
                 "path" => "environments/ledger-pr-1/ledger/api_key",
                 "version" => 2
               },
               %{
                 "name" => "smtp_password",
                 "path" => "templates/sandbox/ledger/smtp_password",
                 "version" => 1
               }
             ] = deployment.spec["secrets"]
    end

    test "of an environment made from no template never resolves to a template's default (FM-23)",
         c do
      {:ok, _template} = Templates.create(c.admin, %{"name" => "sandbox"})
      :ok = set(c, {:template, "sandbox"}, "smtp_password")

      assert deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}])) ==
               {:error, :secret_unresolved}
    end
  end

  # A rotation's objects are written by a task once it is decided: the test waits for its write,
  # and for the deployment it moved.
  defp written_by_rotation(deployment) do
    assert_receive {:deployment, %{"deployment" => id} = written} when id == deployment.id, 5_000

    Enum.find_value(1..50, fn _ ->
      moved = Repo.reload!(deployment)
      if moved.state == :pending, do: Process.sleep(20) && nil, else: {written, moved}
    end) || flunk("the rotation's objects were written, and it stayed pending")
  end

  # A deployment that says its binding's data was ready, as a later one does, or not, as a first
  # one does, and its binding with `ready_at`: nil once a person started it again without data
  # (D-170). Its own environment each time, so a rotation decided earlier in the test does not
  # record the data ready again.
  defp deployed_with_data_ready(c, said, ready_at) do
    environment = environment_fixture()
    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    :ok = set(c, {:environment, environment.name}, "smtp_password")
    {:ok, deployed} = deploy(c.admin, environment, declaring([%{"name" => "smtp_password"}]))
    assert_received {:deployment, _deployed}

    # D-196: and decided before the place was recorded, which a rotation writes from the register.
    data = Map.delete(deployed.spec["data"], "location")
    data = if said, do: Map.put(data, "ready", true), else: data
    deployed |> Ecto.Changeset.change(spec: %{deployed.spec | "data" => data}) |> Repo.update!()

    Repo.one!(
      from b in Ehos.Resources.Binding,
        where:
          b.application_id == ^deployed.application_id and b.environment_id == ^environment.id
    )
    |> Ecto.Changeset.change(data_ready_at: ready_at)
    |> Repo.update!()
    |> then(&{environment, &1})
  end

  defp rotations(outcome) do
    Repo.all(from e in Event, where: e.action == "deployment.rotate" and e.outcome == ^outcome)
  end

  describe "a rotation (D-99, FM-25)" do
    test "moves a deployment given the secret unpinned to the new version, recorded", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, first} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _first}

      assert {:ok, %{version: 2, rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert rotated.state == :pending
      assert rotated.image == first.image
      assert rotated.manifest_version_id == first.manifest_version_id
      assert [%{"version" => 2, "pinned" => false}] = rotated.spec["secrets"]
      assert rotated.spec["deployment"] == rotated.id

      {written, moved} = written_by_rotation(rotated)
      assert written == rotated.spec
      assert moved.state == :activating

      assert [event] = rotations(:allowed)
      assert event.details["replaces"] == first.id
    end

    # D-EI: what the deployment it replaces exports, or why its export is paused.
    @tag evidence: "D-EI"
    test "keeps the export document of the deployment it replaces, or its refusal", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      manifest = Jason.encode!(declaring([%{"name" => "smtp_password"}]))

      {:ok, first} =
        Deployments.deploy(c.admin, c.target, @image, manifest,
          ei_export: Ehos.EiExportFixtures.export_bytes()
        )

      assert_received {:deployment, _first}
      assert is_binary(first.ei_export_document_id)

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert {rotated.ei_export_document_id, rotated.ei_export_refusal} ==
               {first.ei_export_document_id, nil}

      refused = Ehos.EiExportFixtures.export_document(%{"application" => "orders"})

      {:ok, paused} =
        Deployments.deploy(c.admin, c.target, @image, manifest,
          ei_export: Ehos.EiExportFixtures.export_bytes(refused)
        )

      assert_received {:deployment, _paused}

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert {rotated.ei_export_document_id, rotated.ei_export_refusal} ==
               {nil, paused.ei_export_refusal}

      assert [_ | _] = paused.ei_export_refusal
    end

    # #1042: a deployment made from a build keeps naming it once a rotation replaces it (D-146).
    test "keeps the build the deployment it replaces was made from", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, first} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _first}

      build =
        Repo.insert!(%Build{
          application_id: first.application_id,
          image: first.image,
          image_digest: first.image_digest,
          manifest: "{}",
          manifest_digest: "sha256:" <> String.duplicate("d", 64),
          bundle_digest: String.duplicate("e", 64),
          graph_skipped_versions: [],
          stated: %{},
          registered_by_id: c.admin.person.id,
          registered_at: DateTime.utc_now()
        })

      Repo.update_all(from(d in Deployment, where: d.id == ^first.id), set: [build_id: build.id])

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert rotated.build_id == build.id
      written_by_rotation(rotated)
    end

    # D-135 (#902): the hosts it puts in force again are recorded, as a deployment's are.
    @tag evidence: "D-135"
    test "names the hosts outside the installation it puts in force again", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")

      reaching =
        [%{"name" => "smtp_password"}]
        |> declaring()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [
          %{"host" => "registry.example.org"},
          %{"host" => "registry.example.org", "port" => 80}
        ])

      {:ok, _first} = deploy(c.admin, c.target, reaching)
      assert_received {:deployment, _first}

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      written_by_rotation(rotated)
      assert [event] = rotations(:allowed)
      assert event.details["egress"] == ["registry.example.org:80", "registry.example.org:443"]

      # In the order the deployment's own record gives them.
      [deployed] =
        Repo.all(
          from e in Event, where: e.action == "deployment.deploy" and e.outcome == :allowed
        )

      assert event.details["egress"] == deployed.details["egress"]
    end

    test "names no host when the deployment it replaces names none", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, _first} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _first}

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      written_by_rotation(rotated)
      assert [event] = rotations(:allowed)
      refute Map.has_key?(event.details, "egress")
    end

    test "names the graph documents and skipped versions of the deployment it replaces (D-123)",
         c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")

      {:ok, first} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          Jason.encode!(declaring([%{"name" => "smtp_password"}])),
          documents: [ledger_graph(), ledger_graph_of_version(2)]
        )

      assert_received {:deployment, _first}

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert [%{domain: "ledger"}] = carried = Landscape.documents(rotated)
      assert carried == Landscape.documents(first)
      assert rotated.graph_skipped_versions == [2]
    end

    @tag evidence: "D-214"
    test "keeps the assistant document of the deployment it replaces", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")

      {:ok, first} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          Jason.encode!(declaring([%{"name" => "smtp_password"}])),
          assistant: Ehos.AssistantFixtures.bytes([{"ledger.flag_entry", "command"}])
        )

      assert_received {:deployment, _first}
      assert first.assistant_document_id

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert rotated.assistant_document_id == first.assistant_document_id
    end

    test "leaves a deployment given the secret pinned in the version it pinned, recording nothing",
         c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")

      {:ok, pinned} =
        deploy(c.admin, c.target, declaring([%{"name" => "smtp_password", "version" => 1}]))

      assert {:ok, %{version: 2, rotated: []}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert [%{"version" => 1, "pinned" => true}] = Repo.reload!(pinned).spec["secrets"]
      assert rotations(:allowed) == [] and rotations(:refused) == []
    end

    test "of a template's default moves the ephemeral environments' deployments given it", c do
      {:ok, template} = Templates.create(c.admin, %{"name" => "sandbox"})
      environment = ephemeral(c, template, "ledger-pr-2")
      :ok = set(c, {:template, "sandbox"}, "smtp_password")
      {:ok, _first} = deploy(c.admin, environment, declaring([%{"name" => "smtp_password"}]))

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:template, "sandbox"},
                 "smtp_password",
                 @value
               )

      assert rotated.environment_id == environment.id

      assert [%{"path" => "templates/sandbox/ledger/smtp_password", "version" => 2}] =
               rotated.spec["secrets"]

      written_by_rotation(rotated)
    end

    # D-170 (#1743): data dropped with its deployment may be gone while its binding stays, so a
    # rotation never says it was ready, though the binding recorded it.
    test "of an ephemeral environment never says its data was ready", c do
      {:ok, template} = Templates.create(c.admin, %{"name" => "sandbox"})
      environment = ephemeral(c, template, "ledger-pr-3")
      :ok = set(c, {:template, "sandbox"}, "smtp_password")
      {:ok, first} = deploy(c.admin, environment, declaring([%{"name" => "smtp_password"}]))
      assert first.spec["data"]["reclaim"] == "delete"

      Repo.update_all(
        from(b in Ehos.Resources.Binding, where: b.environment_id == ^environment.id),
        set: [data_ready_at: ~U[2026-11-01 08:00:00Z]]
      )

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:template, "sandbox"},
                 "smtp_password",
                 @value
               )

      refute Map.has_key?(rotated.spec["data"], "ready")
      assert rotated.spec["data"]["location"] == %{"provider" => "cloudnativepg"}
      written_by_rotation(rotated)
    end

    test "moves a deployment given a template's default to the environment's own value, once set",
         c do
      {:ok, template} = Templates.create(c.admin, %{"name" => "sandbox"})
      environment = ephemeral(c, template, "ledger-pr-3")
      :ok = set(c, {:template, "sandbox"}, "smtp_password")
      {:ok, _first} = deploy(c.admin, environment, declaring([%{"name" => "smtp_password"}]))

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, "ledger-pr-3"},
                 "smtp_password",
                 @value
               )

      assert [%{"path" => "environments/ledger-pr-3/ledger/smtp_password", "version" => 1}] =
               rotated.spec["secrets"]

      written_by_rotation(rotated)
    end

    test "moves the deployment in force though a later one failed", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, running} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _running}

      # A later deployment the cluster refused leaves the running one's objects.
      mock_apply_deployment_timeout()
      mock_deployment_spec_not_found()

      {:error, {:cluster_refused, _failed}} =
        deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))

      mock_apply_deployment_reported()

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert rotated.spec["image"] == running.spec["image"]
      written_by_rotation(rotated)
    end

    test "by a person keeps the deployer and the identity a pipeline deployed through (#559)",
         c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, first} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _first}

      # As a pipeline's deployment records it (D-110): the person it acted for, and a principal
      # it went through, which a rotation only copies.
      acted_for = person_fixture()
      through = person_fixture()

      # D-129: and where its image came from, which a rotation does not change either.
      source = %{"kind" => "github_run", "repository" => "EmpoweredHouse/ledger", "run_id" => 1}

      first
      |> Ecto.Changeset.change(
        deployed_by_id: acted_for.id,
        deployed_through_id: through.id,
        source: source
      )
      |> Repo.update!()

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert rotated.deployed_by_id == acted_for.id
      assert rotated.deployed_through_id == through.id
      assert rotated.source == source
      assert [%Event{actor_id: actor}] = rotations(:allowed)
      assert actor == c.admin.person.id
      written_by_rotation(rotated)
    end

    test "that a setting did not finish is finished by the poller's pass, as EHOS's own decision",
         c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, first} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _first}
      through = person_fixture()
      first |> Ecto.Changeset.change(deployed_through_id: through.id) |> Repo.update!()

      # The new version, as a setting whose process died before it moved anything leaves it.
      secret = Repo.one!(from s in Secrets.Secret, where: s.name == "smtp_password")

      Repo.insert!(%Secrets.Version{
        secret_id: secret.id,
        version: 2,
        set_by_id: person_fixture().id
      })

      secret |> Ecto.Changeset.change(current_version: 2) |> Repo.update!()

      assert [rotated] = Deployments.rotate_lagging()
      assert [%{"version" => 2}] = rotated.spec["secrets"]
      # Still its deployer's, not the setter's (D-105, #559).
      assert rotated.deployed_by_id == c.admin.person.id
      assert rotated.deployed_through_id == through.id
      written_by_rotation(rotated)

      assert [event] = rotations(:allowed)
      assert event.details["replaces"] == first.id
      assert Deployments.rotate_lagging() == []
    end

    test "that failed is not decided again until the secret is set again", c do
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      {:ok, _running} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _running}

      # The cluster refuses the rotation's write.
      mock_apply_deployment_timeout()
      mock_deployment_spec_not_found()

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      assert Enum.find_value(1..100, fn _ ->
               Process.sleep(10)
               Repo.reload!(rotated).state == :failed
             end)

      assert Deployments.rotate_lagging() == []
      assert length(rotations(:allowed)) == 1
    end

    test "of one environment's secret moves none in another, which the governance plane's pass does",
         c do
      staging = environment_fixture()
      default_binding_fixture(staging, resource_fixture(serves: :non_production))
      :ok = set(c, {:environment, c.target.name}, "smtp_password")
      :ok = set(c, {:environment, staging.name}, "smtp_password")
      {:ok, target} = deploy(c.admin, c.target, declaring([%{"name" => "smtp_password"}]))
      assert_received {:deployment, _production}

      # Production lags, as a setting whose rotation was cut short leaves it.
      secret = Repo.one!(from s in Secrets.Secret, where: s.environment_id == ^c.target.id)

      Repo.insert!(%Secrets.Version{
        secret_id: secret.id,
        version: 2,
        set_by_id: c.admin.person.id
      })

      secret |> Ecto.Changeset.change(current_version: 2) |> Repo.update!()

      assert {:ok, %{rotated: []}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, staging.name},
                 "smtp_password",
                 @value
               )

      assert [rotated] = Deployments.rotate_lagging()
      assert rotated.environment_id == target.environment_id
      written_by_rotation(rotated)
    end

    # D-170 (#1743): whether the data was ready is the binding's, as a deployment's claim reads it:
    # "Start again without data" forgets it, and a first deployment's activation records it.
    test "says the data was ready exactly when its binding says so", c do
      for said <- [true, false],
          {ready_at, ready?} <- [{~U[2026-11-01 08:00:00Z], true}, {nil, false}] do
        {environment, binding} = deployed_with_data_ready(c, said, ready_at)

        assert {:ok, %{rotated: [rotated]}} =
                 Deployments.set_secret(
                   c.admin,
                   "ledger",
                   {:environment, environment.name},
                   "smtp_password",
                   @value
                 )

        assert Map.has_key?(rotated.spec["data"], "ready") == ready?, inspect({said, ready_at})
        assert rotated.spec["data"]["schema"] == binding.schema
        assert rotated.spec["data"]["location"] == %{"provider" => "cloudnativepg"}
        written_by_rotation(rotated)
      end
    end

    test "keeps a pinned secret as it is given, though its version is no longer kept", c do
      :ok = set(c, {:environment, c.target.name}, "api_key")
      :ok = set(c, {:environment, c.target.name}, "smtp_password")

      {:ok, first} =
        deploy(
          c.admin,
          c.target,
          declaring([%{"name" => "api_key", "version" => 1}, %{"name" => "smtp_password"}])
        )

      assert_received {:deployment, _first}

      Repo.delete_all(
        from v in Secrets.Version,
          where:
            v.version == 1 and
              v.secret_id in subquery(
                from s in Secrets.Secret, where: s.name == "api_key", select: s.id
              )
      )

      assert {:ok, %{rotated: [rotated]}} =
               Deployments.set_secret(
                 c.admin,
                 "ledger",
                 {:environment, c.target.name},
                 "smtp_password",
                 @value
               )

      [api_key, smtp] = rotated.spec["secrets"]
      assert api_key == hd(first.spec["secrets"])
      assert smtp["version"] == 2
      written_by_rotation(rotated)
    end
  end

  defp mock_apply_deployment_reported do
    test = self()

    stub(ClusterMock, :apply_deployment, fn spec ->
      send(test, {:deployment, spec})
      :ok
    end)
  end

  defp mock_apply_deployment_timeout,
    do: stub(ClusterMock, :apply_deployment, fn _spec -> {:error, :timeout} end)

  defp mock_deployment_spec_not_found,
    do: stub(ClusterMock, :deployment_spec, fn _name -> {:error, :not_found} end)
end

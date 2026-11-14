defmodule Ehos.UtilityServicePromotionTest do
  # D-175 (#1599): a utility service is deployed to an ephemeral environment of its own and
  # reaches production only by a promotion, approved as an application's is (D-105): by a person
  # who holds ehos.release.approve over it, with ehos.application.register while another authority
  # comes into force; a platform operator deploys it and never approves it.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{Deployment, Promotion}
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Promotions.ReaderCheck

  @moduletag evidence: "D-175"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    name = "invoice-pdf-#{System.unique_integer([:positive])}"

    production = environment_fixture(%{type: "production"})
    {:ok, version, :created} = Applications.submit_manifest(admin, manifest(name))
    service = Repo.get!(Applications.Application, version.application_id)

    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, service.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, service.id})

    mock_apply_application_ok()
    mock_apply_deployment_reported()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(developer), %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => name,
        "template" => template.name
      })

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(developer), ephemeral, @image, manifest(name))

    assert_received {:written, %{"kind" => "service"}}

    %{
      admin: admin,
      name: name,
      service: service,
      production: production,
      developer: Scope.for_person(developer),
      owner: owner,
      candidate: activated(candidate)
    }
  end

  defp manifest(name) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    })
  end

  # Seen running, as the poller makes it from the status the operator writes.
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

  defp mock_apply_deployment_reported do
    test = self()

    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)
  end

  defp request(c, scope),
    do: Promotions.request(scope, c.name, c.candidate.id, c.production.name)

  test "is approved by its process owner who may also register it, into production", c do
    {:ok, promotion} = request(c, c.developer)

    # Its first version in production puts its authority in force there.
    assert Promotions.approve(Scope.for_person(c.owner), promotion.id) == {:error, :forbidden}

    bind_role(c.owner, "ehos.registrar", {:application, c.service.id, c.production.id})

    assert {:ok, %Promotion{state: :approved, deployment: deployment}} =
             Promotions.approve(Scope.for_person(c.owner), promotion.id)

    assert_received {:written, %{"kind" => "service", "environment" => environment} = spec}
    assert environment == c.production.name
    refute Map.has_key?(spec, "data")
    assert deployment.image_digest == c.candidate.image_digest
  end

  test "is deployed and its promotion asked for by a platform operator, who never approves it",
       c do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    operator = Scope.for_person(operator)

    assert {:ok, promotion} = request(c, operator)
    assert Promotions.approve(operator, promotion.id) == {:error, :forbidden}
    assert Repo.reload!(promotion).state == :requested
  end

  # A utility service carries no graph document and reads no name: no promotion of it breaks a
  # reader, and none of an application lists it as a reader EHOS could not check.
  describe "the readers a promotion affects (D-132)" do
    @describetag evidence: "D-132"

    setup c do
      bind_role(c.owner, "ehos.registrar", {:application, c.service.id, c.production.id})
      {:ok, promotion} = request(c, c.developer)

      {:ok, %Promotion{deployment: running}} =
        Promotions.approve(Scope.for_person(c.owner), promotion.id)

      assert_received {:written, _spec}
      %{running: activated(running)}
    end

    test "of a utility service's own are none", c do
      assert ReaderCheck.check(c.production.id, c.service, c.candidate) == ReaderCheck.none()
    end

    test "of an application beside a utility service do not list the service as unchecked", c do
      name = "office-client-#{System.unique_integer([:positive])}"

      manifest =
        @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name) |> Jason.encode!()

      {:ok, version, :created} = Applications.submit_manifest(c.admin, manifest)
      application = Repo.get!(Applications.Application, version.application_id)

      assert %{unchecked: []} = ReaderCheck.check(c.production.id, application, c.candidate)
    end
  end
end

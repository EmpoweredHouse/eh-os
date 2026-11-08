defmodule Ehos.PromotionsMailRelayTest do
  # D-141: a promotion's review names a host it adds that is the installation's mail relay, as a
  # deployment's does; production is reached only by promotion (D-105).
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions

  @moduletag evidence: "D-141"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    mock_relay("smtp-relay.example.com")
    mock_answers()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    {:ok, same, _} = Applications.submit_manifest(admin, File.read!(@v2))
    {:ok, _} = put_in_force(admin, same, production)

    developer = Scope.for_person(person_fixture())
    bind_role(developer.person, "ehos.application_administrator", {:application, application.id})

    mock_apply_application_ok()
    mock_apply_deployment_ok()

    mock_environment_status_not_found()
    mock_apply_environment_ok()

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(developer, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => template.name
      })

    %{admin: admin, developer: developer, production: production, ephemeral: ephemeral}
  end

  defp promoted(c, hosts) do
    reaching =
      File.read!(@v2)
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
      |> put_in(["needs", "egress"], Enum.map(hosts, &%{"host" => &1, "port" => 465}))

    {:ok, deployment} =
      Deployments.deploy(c.developer, c.ephemeral, @image, Jason.encode!(reaching))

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
    %Deployment{state: :active} = candidate = Repo.reload!(deployment)

    {:ok, promotion} =
      Promotions.request(c.developer, "ledger", candidate.id, c.production.name)

    promotion
  end

  test "names a host it adds that is the relay, and only that one", c do
    promotion = promoted(c, ["smtp-relay.example.com", "registry.example.org"])

    assert {:ok, review} = Promotions.review(c.admin, promotion.id)
    assert review.mail_relay == ["smtp-relay.example.com:465"]
  end

  test "names none when it adds no relay", c do
    promotion = promoted(c, ["registry.example.org"])

    assert {:ok, review} = Promotions.review(c.admin, promotion.id)
    assert review.mail_relay == []
  end

  # Every name resolves to nothing: only the relay's own name is the relay.
  defp mock_answers, do: stub(Ehos.DNSMock, :answers, fn _name, _type, _timeout_ms -> [] end)

  defp mock_relay(host), do: Hammox.stub(Ehos.Mailer.SettingsMock, :relay, fn -> host end)

  defp mock_apply_application_ok, do: stub(ClusterMock, :apply_application, fn _name -> :ok end)

  defp mock_apply_deployment_ok,
    do: stub(ClusterMock, :apply_deployment, fn _deployment -> :ok end)

  defp mock_environment_status_not_found,
    do: stub(Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)

  defp mock_apply_environment_ok,
    do: stub(Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)
end

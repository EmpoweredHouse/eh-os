defmodule Ehos.PromotionsMailRelayTest do
  # D-141: a promotion's review names a host it adds that is the installation's mail relay, as a
  # deployment's does; production is reached only by promotion (D-105). Not async: it configures
  # the relay, which every review reads.
  use Ehos.DataCase, async: false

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
    mailer = Application.get_env(:ehos, Ehos.Mailer)
    Application.put_env(:ehos, Ehos.Mailer, Keyword.put(mailer, :relay, "smtp-relay.example.com"))
    mock_answers()
    on_exit(fn -> Application.put_env(:ehos, Ehos.Mailer, mailer) end)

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

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} = Templates.bind(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Environments.create_ephemeral(developer, %{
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
end

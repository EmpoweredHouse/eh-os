defmodule Ehos.ServiceCopiesFixtures do
  @moduledoc """
  A utility service in force in a production environment, an application that calls it, and an
  environment template, for D-188's service entries (#1713). `service_in_production/2` puts the
  service there by a promotion the administrator approves, naming the hosts outside given; each
  name is unique, so the modules that use it do not meet on a name. The cluster's writes are
  stubbed.

  A module that uses it is not async: each promotion makes an ephemeral environment, which takes
  one lock of the installation's (as `Ehos.ServiceHostsPromotionTest` says).
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ecto.Query, warn: false
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Promotions
  alias Ehos.Repo

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)

  @doc """
  An administrator, another who approves its promotions, a production environment, a template, and the names of a service and an
  application that calls it, neither registered yet.
  """
  def service_copies do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    # D-105: whoever asks for a promotion does not approve it.
    approver = person_fixture()
    bind_role(approver, "ehos.administrator")
    n = System.unique_integer([:positive])
    {:ok, template} = Templates.create(admin, %{"name" => "previews-#{n}"})

    %{
      admin: admin,
      approver: Scope.for_person(approver),
      template: template,
      production: environment_fixture(%{type: "production"}),
      service: "invoice-pdf-#{n}",
      caller: "office-#{n}"
    }
  end

  @doc """
  The service of `c` in force and active in `c.production`, naming `egress` (each
  `%{"host" => …, "port" => …}`), and its application.
  """
  def service_in_production(c, egress \\ [], needs \\ %{}) do
    _active = promoted(c, c.service, service_manifest(c.service, egress, needs))
    Applications.get_application_by_name(c.service)
  end

  @doc "The caller of `c`, registered with a version that asks for the service of `c`."
  def caller(c) do
    {:ok, _version, _created} =
      Applications.submit_manifest(c.admin, caller_manifest(c.caller, [c.service]))

    Applications.get_application_by_name(c.caller)
  end

  @doc """
  A utility service's manifest, naming the hosts outside `egress`, and the other needs `needs`
  (as `%{"secrets" => […]}`).
  """
  def service_manifest(name, egress, needs \\ %{}) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => Map.merge(if(egress == [], do: %{}, else: %{"egress" => egress}), needs)
    })
  end

  @doc "An application's manifest of no database, asking for the utility services `services`."
  def caller_manifest(name, services) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})
    |> Map.put("needs", %{"services" => Enum.map(services, &%{"name" => &1})})
    |> Jason.encode!()
  end

  # A candidate in an ephemeral environment of the application, promoted to production and moved
  # to active as the poller would.
  defp promoted(c, name, manifest) do
    {:ok, _version, _created} = Applications.submit_manifest(c.admin, manifest)
    {:ok, candidate} = Deployments.deploy(c.admin, own_ephemeral(c, name), @image, manifest)
    candidate = activated(candidate)
    {:ok, promotion} = Promotions.request(c.admin, name, candidate.id, c.production.name)
    {:ok, %{deployment: %Deployment{} = deployed}} = Promotions.approve(c.approver, promotion.id)
    activated(deployed)
  end

  defp own_ephemeral(c, name) do
    %{id: id} = Applications.get_application_by_name(name)

    Repo.one(
      from e in Environment,
        where: e.application_id == ^id and is_nil(e.removed_at),
        limit: 1
    ) || created_ephemeral(c, name)
  end

  @doc "A new ephemeral environment of the application `name`, made from the template of `c`."
  def preview(c, name), do: created_ephemeral(c, name)

  defp created_ephemeral(c, name) do
    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => name,
        "template" => c.template.name
      })

    ephemeral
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
end

defmodule Ehos.PromotionReadersFixtures do
  @moduledoc """
  Two applications in one production environment, for D-132's check (#725): `sales` and `office`,
  each named uniquely from `ledger`'s second manifest, with a developer who may open both, one who
  may open only `sales` (`stranger`), `sales`'s process owner (`owner`) and a process owner of both
  (`both`). `in_production/4` puts an application there by a promotion the administrator approves; its
  `subscribes:` option names the events its manifest subscribes to (D-41).
  The cluster's writes are stubbed, each told to the test process as `{:written, spec}`.
  """

  import ExUnit.Assertions
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment, Promotion}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Repo

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  @doc "The two applications in production, the people, and the template a candidate runs on."
  def two_applications do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))

    n = System.unique_integer([:positive])
    sales = application(admin, "sales-#{n}")
    office = application(admin, "office-#{n}")

    # The publisher's developer, who may also open the reader; one who may open only the
    # publisher; its process owner; and a process owner of both.
    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, sales.id})
    bind_role(developer, "ehos.application_administrator", {:application, office.id})
    stranger = person_fixture()
    bind_role(stranger, "ehos.application_administrator", {:application, sales.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, sales.id})
    both = person_fixture()
    bind_role(both, "ehos.process_owner", {:application, sales.id})
    bind_role(both, "ehos.process_owner", {:application, office.id})

    test = self()

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    {:ok, template} = Templates.create(admin, %{"name" => "sandbox-#{n}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    %{
      admin: admin,
      developer: Scope.for_person(developer),
      stranger: Scope.for_person(stranger),
      owner: Scope.for_person(owner),
      both: Scope.for_person(both),
      production: production,
      template: template,
      sales: sales,
      office: office
    }
  end

  @doc "An application named `name`, from `ledger`'s second manifest."
  def application(admin, name) do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)
    {:ok, version, :created} = Applications.submit_manifest(admin, Jason.encode!(manifest))
    Repo.get!(Ehos.Applications.Application, version.application_id)
  end

  defp manifest(application, opts) do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(application.name)

    case Keyword.get(opts, :subscribes, []) do
      [] ->
        manifest

      names ->
        manifest
        |> Map.put("schema", "ehos.manifest/v10")
        |> put_in(
          ["needs", "subscribes"],
          for(name <- names, do: %{"name" => name, "consumers" => [consumer(application)]})
        )
    end
  end

  defp consumer(application), do: "#{application.name}.books:inbox:read"

  @doc """
  A candidate of `application` carrying `documents`, active in an ephemeral environment; its
  `subscribes:` option as `in_production/4`'s.
  """
  def candidate(c, application, documents, opts \\ []) do
    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.developer, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => application.name,
        "template" => c.template.name
      })

    {:ok, deployment} =
      Deployments.deploy(
        c.developer,
        environment,
        @image,
        Jason.encode!(manifest(application, opts)),
        documents: documents
      )

    _written = assert_receive {:written, %{"deployment" => id}} when id == deployment.id
    activated(deployment)
  end

  @doc "`deployment` seen running, as the poller makes it."
  def activated(deployment) do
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

  @doc """
  `application` in production carrying `documents`; `active` unless `active: false`, and
  subscribing in its manifest to the names `subscribes:` gives.
  """
  def in_production(c, application, documents, opts \\ []) do
    candidate = candidate(c, application, documents, opts)

    {:ok, promotion} =
      Promotions.request(c.developer, application.name, candidate.id, c.production.name)

    {:ok, %Promotion{deployment: deployment}} = Promotions.approve(c.admin, promotion.id)
    _written = assert_receive {:written, %{"deployment" => id}} when id == deployment.id
    deployment = Repo.reload!(deployment)

    if Keyword.get(opts, :active, true), do: activated(deployment), else: deployment
  end

  @doc "`application`'s one domain document, publishing and subscribing to the names given."
  def graph(application, publishes, subscribes \\ []),
    do: [domain_graph(application.name, publishes, subscribes)]

  @doc "The name `name` under `application`'s."
  def v(application, name), do: "#{application.name}.#{name}"
end

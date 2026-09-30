defmodule Ehos.DeploymentDecisionsTest do
  # D-52, D-53, D-54, D-55: deploying an image by digest with its manifest is one decision, which
  # keeps the manifest, puts it in force, binds each need and writes the cluster's objects, or
  # refuses, records why, and writes nothing (FM-28).
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{Cluster, ClusterMock, Deployment}
  alias Ehos.Resources.Binding

  @moduletag evidence: "D-52"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    production = environment_fixture(%{type: "production"})
    resource = resource_fixture(serves: :production)
    default_binding_fixture(production, resource)

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = Applications.activate(admin, version, production)

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    %{
      admin: admin,
      operator: Scope.for_person(operator),
      production: production,
      resource: resource,
      v1: version
    }
  end

  defp v2, do: @v2 |> File.read!() |> Jason.decode!()

  defp deploy(scope, environment, document, image \\ @image),
    do: Deployments.deploy(scope, environment, image, Jason.encode!(document))

  # The cluster takes every write, and says what it was given.
  defp cluster_takes_it do
    test = self()

    ClusterMock
    |> stub(:apply_application, fn name ->
      send(test, {:application, name})
      :ok
    end)
    |> stub(:apply_deployment, fn deployment ->
      send(test, {:deployment, deployment})
      :ok
    end)
  end

  defp events(outcome) do
    Repo.all(
      from e in Event,
        where: e.action == "deployment.deploy" and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  defp deployments, do: Repo.all(Deployment)

  describe "a deployment allowed" do
    test "keeps the manifest, puts it in force, binds its database and writes both objects", c do
      cluster_takes_it()

      assert {:ok, %Deployment{} = deployment} = deploy(c.admin, c.production, v2())

      assert deployment.state == :activating
      assert deployment.image == @image
      assert deployment.image_digest == "sha256:" <> String.duplicate("a", 64)
      assert deployment.names == ["ledger"]

      application = Applications.get_application_by_name("ledger")
      in_force = Applications.version_in_force(application, c.production)
      assert in_force.id == deployment.manifest_version_id
      assert in_force.digest == deployment.manifest_digest
      assert in_force.authority_digest == deployment.authority_digest

      # D-54: the application's own binding, with its schema, used from now on.
      schema = "ledger_#{String.replace(c.production.name, "-", "_")}"

      assert %Binding{resource_id: resource_id, used_at: %DateTime{}} =
               Repo.get_by(Binding,
                 application_id: application.id,
                 environment_id: c.production.id
               )

      assert resource_id == c.resource.id

      assert_received {:application, "ledger"}
      assert_received {:deployment, written}

      assert Cluster.spec(written) == %{
               "application" => "ledger",
               "environment" => c.production.name,
               "image" => @image,
               "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
               "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
               "migrate" => ["/app/bin/migrate"],
               "data" => %{"resource" => c.resource.name, "schema" => schema}
             }

      assert [event] = events(:allowed)
      assert event.details["deployment_id"] == deployment.id
      assert event.details["image"] == @image
      assert event.details["digest"] == deployment.manifest_digest
      assert event.details["activation"]["authority"] == "unchanged"
    end

    test "needs only ehos.application.deploy when the manifest changes no one's authority", c do
      cluster_takes_it()

      # The v2 offers what the v1 in force offers, so its authority digest is the same (D-52).
      assert {:ok, %Deployment{}} = deploy(c.operator, c.production, v2())
    end

    test "of an application EHOS does not know yet creates it, for someone who may at the whole platform",
         c do
      cluster_takes_it()
      other = rename_v2(v2(), "payroll")

      assert {:ok, %Deployment{names: ["payroll"]}} = deploy(c.admin, c.production, other)
      assert Applications.get_application_by_name("payroll")
      assert_received {:application, "payroll"}
    end

    test "a second time keeps the binding the first made, and records a new deployment", c do
      cluster_takes_it()

      {:ok, first} = deploy(c.admin, c.production, v2())
      {:ok, second} = deploy(c.admin, c.production, v2(), String.replace(@image, "aaaa", "bbbb"))

      refute first.id == second.id
      assert Repo.aggregate(Binding, :count) == 2
    end

    test "whose write timed out but landed is confirmed by reading the object back", c do
      test = self()

      ClusterMock
      |> stub(:apply_application, fn _name -> :ok end)
      |> stub(:apply_deployment, fn deployment ->
        send(test, {:deployment, deployment})
        {:error, :timeout}
      end)
      |> stub(:deployment_spec, fn _name ->
        receive do
          {:deployment, deployment} -> {:ok, Cluster.spec(deployment)}
        end
      end)

      assert {:ok, %Deployment{}} = deploy(c.admin, c.production, v2())
    end
  end

  describe "a deployment refused" do
    test "for someone who deploys nowhere near the environment, before the document is read", c do
      for scope <- [Scope.for_person(person_fixture()), nil] do
        assert Deployments.deploy(scope, c.production, @image, "not a manifest") ==
                 {:error, :forbidden}
      end

      assert [_, _] = events(:refused)
      assert deployments() == []
    end

    test "for an image not pinned by digest, or a document that is no ehos.manifest/v2", c do
      assert deploy(c.admin, c.production, v2(), "ghcr.io/empoweredhouse/ledger:1") ==
               {:error, :invalid_image}

      assert {:error, [reason]} =
               Deployments.deploy(c.admin, c.production, @image, File.read!(@v1))

      assert reason =~ "needs an ehos.manifest/v2"

      assert {:error, [_ | _]} = Deployments.deploy(c.admin, c.production, @image, "{")

      assert [invalid | _] = events(:refused)
      assert invalid.reason == "invalid_image"
      assert invalid.details["image"] == "ghcr.io/empoweredhouse/ledger:1"
    end

    test "for a deployer who may not register, when the manifest puts another authority in force",
         c do
      grown =
        update_in(v2(), ["offers", "roles"], fn roles ->
          for role <- roles do
            if role["name"] == "ledger.clerk",
              do: %{role | "capabilities" => role["capabilities"] ++ ["ledger.flag_entry"]},
              else: role
          end
        end)

      assert deploy(c.operator, c.production, grown) == {:error, :forbidden}

      assert [event] = events(:refused)
      assert event.details["needs"] == "ehos.application.register"
      assert deployments() == []
    end

    @tag evidence: "FM-28"
    test "when a need cannot be bound, and nothing reaches the cluster", c do
      staging = environment_fixture()

      assert deploy(c.admin, staging, v2()) == {:error, :unbound}

      assert [event] = events(:refused)
      assert ["needs.database: " <> _] = event.details["needs"]
      assert deployments() == []
      refute Repo.get_by(Binding, environment_id: staging.id)
    end

    test "when an entry's name is another application's there", c do
      cluster_takes_it()

      # ledger-api's web and ledger's api are both ledger-api (D-55).
      {:ok, _} = deploy(c.admin, c.production, rename_v2(v2(), "ledger-api"))

      with_api =
        update_in(v2(), ["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))

      assert deploy(c.admin, c.production, with_api) == {:error, :name_taken}

      assert [event] = events(:refused)
      assert event.details["names"] == ["ledger-api"]
      assert event.details["application"] == "ledger-api"
    end

    test "when the cluster refuses the write, and nothing of it is kept", c do
      ClusterMock
      |> stub(:apply_application, fn _name -> :ok end)
      |> stub(:apply_deployment, fn _deployment -> {:error, {:invalid, "spec.image: no"}} end)

      in_force_before =
        Applications.version_in_force(
          Applications.get_application_by_name("ledger"),
          c.production
        )

      assert deploy(c.admin, c.production, v2()) == {:error, :cluster_refused}

      assert deployments() == []
      assert Repo.aggregate(from(b in Binding, where: not is_nil(b.application_id)), :count) == 0

      assert Applications.version_in_force(
               Applications.get_application_by_name("ledger"),
               c.production
             ).id ==
               in_force_before.id

      assert [event] = events(:refused)
      assert event.details["cluster"] =~ "spec.image"
    end

    test "when a write that timed out is not what the cluster holds", c do
      ClusterMock
      |> stub(:apply_application, fn _name -> :ok end)
      |> stub(:apply_deployment, fn _deployment -> {:error, :timeout} end)
      |> stub(:deployment_spec, fn _name -> {:error, :not_found} end)

      assert deploy(c.admin, c.production, v2()) == {:error, :cluster_refused}
      assert deployments() == []
    end

    test "in an environment removed since it was read", c do
      Repo.update!(Ecto.Changeset.change(c.production, removed_at: DateTime.utc_now(:second)))

      assert deploy(c.admin, c.production, v2()) == {:error, :not_found}
    end
  end

  # The same offers under another application's namespace.
  defp rename_v2(document, name) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    document
    |> Map.put("application", name)
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles ->
      Enum.map(roles, fn role ->
        %{
          role
          | "name" => rename.(role["name"]),
            "capabilities" => Enum.map(role["capabilities"], rename)
        }
      end)
    end)
  end
end

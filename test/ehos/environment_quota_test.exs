defmodule Ehos.EnvironmentQuotaTest do
  # D-143, "An environment's own quota" (#1013): whoever holds ehos.environment.manage sets, changes
  # and clears the quota and limits of an environment that is not ephemeral, within
  # environments.ceiling, each a decision recorded as environment_quota.set with what it was and
  # what it became, and written into its EhosEnvironment. A quota below what is deployed is taken,
  # naming what no longer fits.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments.{ClusterMock, Environment, SettingsImpl, SettingsMock}
  alias Ehos.Environments.Quotas

  @moduletag evidence: "D-143"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = environment_fixture(%{type: "production"})
    mock_apply_environment_reported()

    %{admin: Scope.for_person(administrator), production: production}
  end

  defp events(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "environment_quota.set" and e.outcome == ^outcome,
          order_by: [e.occurred_at, e.id]
      )

  test "is set, changed and cleared, each recorded with what it was and what it became", c do
    assert {:ok, %{environment: set, no_longer_fit: []}} =
             EnvironmentLifecycle.set_quota(c.admin, c.production, %{
               "quota" => %{"requests.memory" => "2Gi", "pods" => 10}
             })

    assert set.quota == %{"requests.memory" => "2Gi", "pods" => "10"}
    assert_received {:applied, %Environment{quota: %{"pods" => "10"}}}

    limits = [%{"type" => "Container", "default" => %{"memory" => "1Gi"}}]

    assert {:ok, %{environment: changed}} =
             EnvironmentLifecycle.set_quota(c.admin, set, %{limits: limits})

    assert changed.quota == set.quota
    assert changed.limits == limits

    assert {:ok, %{environment: cleared}} =
             EnvironmentLifecycle.set_quota(c.admin, changed, %{
               "quota" => nil,
               "limits" => []
             })

    assert cleared.quota == nil and cleared.limits == nil
    assert_received {:applied, %Environment{quota: nil, limits: nil}}

    assert [first, second, third] = events(:allowed)
    assert first.capability == "ehos.environment.manage"
    assert first.details["was"] == %{"quota" => nil, "limits" => nil}
    assert first.details["became"]["quota"] == %{"requests.memory" => "2Gi", "pods" => "10"}
    assert second.details["became"]["limits"] == limits
    assert third.details["was"]["limits"] == limits
    assert third.details["became"] == %{"quota" => nil, "limits" => nil}
  end

  test "is refused without ehos.environment.manage, and recorded", c do
    someone = Scope.for_person(person_fixture())

    assert EnvironmentLifecycle.set_quota(someone, c.production, %{
             "quota" => %{"pods" => "1"}
           }) == {:error, :forbidden}

    assert [%Event{reason: "forbidden"}] = events(:refused)
    assert Repo.reload!(c.production).quota == nil
    refute_received {:applied, _environment}
  end

  test "is refused above the ceiling, naming the key", c do
    assert {:error, %Ecto.Changeset{} = changeset} =
             EnvironmentLifecycle.set_quota(c.admin, c.production, %{
               "quota" => %{"requests.memory" => "16Gi"}
             })

    assert errors_on(changeset).quota == ["requests.memory is more than the ceiling's 4Gi"]

    assert {:error, %Ecto.Changeset{} = changeset} =
             EnvironmentLifecycle.set_quota(c.admin, c.production, %{
               "quota" => %{"requests.storage" => "1Ti"}
             })

    assert errors_on(changeset).quota == ["requests.storage is not a key the ceiling names"]
    assert [_, _] = events(:refused)
    refute_received {:applied, _environment}
  end

  test "is taken up to a ceiling the chart raised", c do
    mock_quotas(ceiling: Map.put(Quotas.settings().quota, "requests.memory", "16Gi"))

    assert {:ok, %{environment: %{quota: %{"requests.memory" => "16Gi"}}}} =
             EnvironmentLifecycle.set_quota(c.admin, c.production, %{
               "quota" => %{"requests.memory" => "16Gi"}
             })
  end

  test "refuses limits that give a CPU limit, or are not a container's within the quota", c do
    for {limits, why} <- [
          {[%{"type" => "Container", "max" => %{"cpu" => "1"}}],
           "a container's max.cpu gives it a CPU limit, which EHOS sets none of"},
          {[%{"type" => "Container", "max" => %{"memory" => "16Gi"}}],
           "a container's max.memory is more than the quota's limits.memory, 8Gi"},
          {[%{"type" => "Pod"}], "holds items of type Container only"}
        ] do
      assert {:error, %Ecto.Changeset{} = changeset} =
               EnvironmentLifecycle.set_quota(c.admin, c.production, %{"limits" => limits})

      assert errors_on(changeset).limits == [why]
    end
  end

  test "is refused for an ephemeral environment, whose quota is its template's", c do
    ephemeral = environment_fixture()

    assert EnvironmentLifecycle.set_quota(c.admin, ephemeral, %{
             "quota" => %{"pods" => "1"}
           }) == {:error, :ephemeral}

    assert [%Event{reason: "ephemeral"}] = events(:refused)
  end

  test "a refusal of the cluster changes nothing", c do
    mock_apply_environment_timeout()
    mock_environment_status_not_found()

    assert EnvironmentLifecycle.set_quota(c.admin, c.production, %{
             "quota" => %{"pods" => "5"}
           }) == {:error, :cluster_refused}

    assert Repo.reload!(c.production).quota == nil
  end

  # D-143, "Narrowing": taken, and the record names the workloads whose next rollout no longer fits.
  test "a quota below what is deployed is taken, naming what no longer fits", c do
    staging = environment_fixture()
    default_binding_fixture(staging, resource_fixture(serves: :non_production))

    mock_deployment_applied()

    {:ok, deployment} =
      Deployments.deploy(c.admin, staging, @image, manifest(%{"memory" => "400Mi"}))

    # As if it had been promoted: in force in production, asking for 400Mi, and room for its
    # rollout beside it.
    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
      set: [environment_id: c.production.id]
    )

    assert {:ok, %{no_longer_fit: []}} =
             EnvironmentLifecycle.set_quota(c.admin, c.production, %{
               "quota" => %{"requests.memory" => "1Gi"}
             })

    assert {:ok, %{environment: narrowed, no_longer_fit: ["ledger"]}} =
             EnvironmentLifecycle.set_quota(c.admin, Repo.reload!(c.production), %{
               "quota" => %{"requests.memory" => "512Mi"}
             })

    assert narrowed.quota == %{"requests.memory" => "512Mi"}
    assert [_first, last] = events(:allowed)
    assert last.details["no_longer_fit"] == ["ledger"]
  end

  defp manifest(compute) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
    |> put_in(["needs", "compute"], compute)
    |> Jason.encode!()
  end

  defp mock_apply_environment_reported do
    test = self()

    stub(ClusterMock, :apply_environment, fn environment ->
      send(test, {:applied, environment})
      :ok
    end)
  end

  defp mock_apply_environment_timeout,
    do: expect(ClusterMock, :apply_environment, fn _environment -> {:error, :timeout} end)

  defp mock_environment_status_not_found,
    do: expect(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)

  defp mock_deployment_applied do
    Deployments.ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)
  end

  # Production's quota settings, with `over` in place of what it names.
  defp mock_quotas(over),
    do:
      Hammox.stub(SettingsMock, :quotas, fn ->
        Map.merge(SettingsImpl.quotas(), Map.new(over))
      end)
end

defmodule Ehos.Operator.AddressMoveTest do
  # D-117, #828: a route an earlier version made in an environment's namespace goes once the
  # entry's address in ehos-addresses has its certificate, so the entry is served throughout, and
  # the deployment says why it waits until then.
  # The installation is one whose certificates cert-manager issues.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{Binding, DeploymentController, Environment, KubeMock, Workload}

  @moduletag evidence: "D-117"
  @moduletag :capture_log

  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"
  # D-172: the uid of the EhosEnvironment its namespace was made for.
  @environment_uid "e7a0c2d4-0000-4000-8000-000000000000"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup do
    issued = %{
      "className" => "traefik",
      "annotations" => %{"cert-manager.io/cluster-issuer" => "ehos-local-ca"},
      "tls" => true
    }

    mock_environment(ingress: issued)

    {:ok, cluster} = Agent.start_link(fn -> %{} end)

    mock_cluster(cluster)

    put(
      cluster,
      put_in(
        Environment.namespace("production", @environment_uid, "production"),
        ["metadata", "uid"],
        @namespace_uid
      )
    )

    # The route an earlier version made for ledger's web, and its certificate.
    put(cluster, %{
      "kind" => "Ingress",
      "metadata" => %{
        "name" => "ledger",
        "namespace" => "ehos-env-production",
        "labels" => Binding.labels(%{application: "ledger", environment: "production"})
      }
    })

    put(cluster, %{
      "kind" => "Secret",
      "metadata" => %{"name" => "ehos-tls-ledger", "namespace" => "ehos-env-production"}
    })

    %{cluster: cluster}
  end

  defp key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  defp put(cluster, manifest), do: Agent.update(cluster, &Map.put(&1, key(manifest), manifest))

  defp fetch(cluster, kind, namespace, name),
    do: Agent.get(cluster, &Map.get(&1, {kind, namespace, name}))

  defp deployment do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "ledger-production",
        "namespace" => "ehos-system",
        "generation" => 1,
        "finalizers" => [DeploymentController.finalizer()]
      },
      "spec" => %{
        "application" => "ledger",
        "environment" => "production",
        "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
        "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
      }
    }
  end

  defp run(action) do
    action
    |> axn(resource: deployment(), conn: %K8s.Conn{})
    |> DeploymentController.call(DeploymentController.init([]))
  end

  defp ready(result), do: Enum.find(status(result)["conditions"], &(&1["type"] == "Ready"))

  defp certificate(cluster, condition) do
    put(cluster, %{
      "kind" => "Certificate",
      "metadata" => %{
        "name" => "ehos-tls-" <> Workload.address_name(@namespace_uid, "ledger"),
        "namespace" => "ehos-addresses"
      },
      "status" => %{"conditions" => [Map.put(condition, "type", "Ready")]}
    })
  end

  test "keeps the earlier route while its address has no certificate, and says why", %{
    cluster: cluster
  } do
    result = run(:add)

    assert %{"status" => "False", "reason" => "AddressNotMoved", "message" => message} =
             ready(result)

    assert message ==
             "ledger.production.ehos.localhost is served from its environment's namespace " <>
               "until its address in ehos-addresses is: cert-manager has not made its " <>
               "certificate yet."

    address = Workload.address_name(@namespace_uid, "ledger")
    assert fetch(cluster, "Ingress", "ehos-addresses", address)
    assert fetch(cluster, "Ingress", "ehos-env-production", "ledger")
    assert fetch(cluster, "Secret", "ehos-env-production", "ehos-tls-ledger")
    # Everything else is applied, the workload among it, and its rollout is observed (D-65).
    assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    assert Enum.find(status(result)["conditions"], &(&1["type"] == "Available"))
  end

  # On an installation whose installer's CA does not yet issue in ehos-addresses.
  test "keeps it while the certificate is refused, saying what refused it", %{cluster: cluster} do
    certificate(cluster, %{"status" => "False", "message" => "admission webhook denied it"})

    assert %{"reason" => "AddressNotMoved", "message" => message} = ready(run(:reconcile))
    assert message =~ "its certificate is not issued: admission webhook denied it."
    assert fetch(cluster, "Ingress", "ehos-env-production", "ledger")
  end

  test "lets it go, with its certificate, once the address's certificate is issued", %{
    cluster: cluster
  } do
    certificate(cluster, %{"status" => "True"})

    assert %{"status" => "True", "reason" => "Applied"} = ready(run(:reconcile))
    refute fetch(cluster, "Ingress", "ehos-env-production", "ledger")
    refute fetch(cluster, "Secret", "ehos-env-production", "ehos-tls-ledger")
  end

  # The chart's settings for environments, with `over` in place of what it names.
  defp mock_environment(over) do
    settings = struct!(Ehos.OperatorSettings.environment(), over)
    stub(Ehos.Operator.SettingsMock, :environment, fn -> settings end)
  end

  # An in-memory cluster: what the operator writes it holds, and what it lists it filters by labels.
  defp mock_cluster(cluster) do
    KubeMock
    |> stub(:get, fn _conn, _api, kind, namespace, name ->
      case Agent.get(cluster, &Map.get(&1, {kind, namespace, name})) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)
    |> stub(:create, fn _conn, manifest ->
      Agent.update(cluster, &Map.put(&1, key(manifest), manifest))
    end)
    |> stub(:apply, fn _conn, manifest ->
      Agent.update(cluster, &Map.put(&1, key(manifest), manifest))
    end)
    |> stub(:list, fn _conn, _api, kind, namespace, labels ->
      {:ok,
       cluster
       |> Agent.get(& &1)
       |> Enum.filter(fn {{k, ns, _name}, object} ->
         k == kind and ns == namespace and
           Enum.all?(labels, fn {key, value} -> object["metadata"]["labels"][key] == value end)
       end)
       |> Enum.map(fn {_key, object} -> object end)}
    end)
    |> stub(:delete, fn _conn, _api, kind, namespace, name ->
      Agent.update(cluster, &Map.delete(&1, {kind, namespace, name}))
    end)
    |> stub(:put_finalizers, fn _conn, _object, _finalizers -> :ok end)
    |> stub(:apply_status, fn _conn, _object -> :ok end)
  end
end

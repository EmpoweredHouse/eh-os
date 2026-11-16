defmodule Ehos.Operator.PullCredentialTest do
  # D-55: the installation's pull credential reaches the operator as a mounted file, which it
  # copies into every environment's namespace, and which every workload's pod names.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{DeploymentController, Environment, EnvironmentController, KubeMock}

  @moduletag evidence: "D-55"
  @moduletag :capture_log
  @moduletag :tmp_dir

  @document ~s({"auths":{"ghcr.io":{"auth":"dXNlcjp0b2tlbg=="}}})

  # D-172: the uid of the EhosEnvironment its namespace was made for.
  @environment_uid "e7a0c2d4-0000-4000-8000-000000000000"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup %{tmp_dir: dir} do
    path = Path.join(dir, ".dockerconfigjson")
    File.write!(path, @document)

    mock_environment(pull_credential: path)
    %{path: path}
  end

  defp environment do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{
        "name" => "production",
        "namespace" => "ehos-system",
        "uid" => @environment_uid,
        "generation" => 1,
        "finalizers" => [EnvironmentController.finalizer()]
      },
      "spec" => %{"type" => "production"}
    }
  end

  defp run(controller, resource) do
    :add
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> controller.call(controller.init([]))
  end

  defp ready(result), do: Enum.find(status(result)["conditions"], &(&1["type"] == "Ready"))

  test "an environment gets the file's credential as ehos-pull, read again on every pass", %{
    path: path
  } do
    mock_realised(self())

    assert %{"status" => "True"} = ready(run(EnvironmentController, environment()))

    assert_received {:applied,
                     %{"kind" => "Secret", "metadata" => %{"name" => "ehos-pull"}} = secret}

    assert Base.decode64!(secret["data"][".dockerconfigjson"]) == @document

    rotated = ~s({"auths":{"ghcr.io":{"auth":"bmV3"}}})
    File.write!(path, rotated)
    run(EnvironmentController, environment())

    assert_received {:applied, %{"kind" => "Secret"} = secret}
    assert Base.decode64!(secret["data"][".dockerconfigjson"]) == rotated
  end

  test "the operator's own copy is written again, so a rotated credential reaches it" do
    mock_realised(self(), {:ok, Environment.pull_secret("production", "{}")})

    assert %{"status" => "True"} = ready(run(EnvironmentController, environment()))
    assert_received {:applied, %{"kind" => "Secret", "metadata" => %{"name" => "ehos-pull"}}}
  end

  test "a copy that cannot be read is said so, and nothing is written" do
    mock_realised(self(), {:error, :timeout})

    assert %{"reason" => "PullCredentialNotApplied"} =
             ready(run(EnvironmentController, environment()))

    refute_received {:applied, %{"kind" => "Secret"}}
  end

  test "a Secret of that name the operator did not make is left as it is, and said so" do
    mock_realised(self(), {:ok, %{"metadata" => %{"name" => "ehos-pull", "labels" => %{}}}})

    assert %{"reason" => "PullCredentialNotApplied", "message" => message} =
             ready(run(EnvironmentController, environment()))

    assert message =~ "is not the operator's"
    refute_received {:applied, %{"kind" => "Secret"}}
  end

  test "a file that is gone or is no credential leaves the environment not ready, saying so", %{
    path: path
  } do
    mock_realised(self())

    File.write!(path, ~s({"not":"auths"}))

    assert %{"reason" => "PullCredentialNotApplied", "message" => message} =
             ready(run(EnvironmentController, environment()))

    assert message =~ "not a .dockerconfigjson document"

    File.rm!(path)

    assert %{"reason" => "PullCredentialNotApplied", "message" => message} =
             ready(run(EnvironmentController, environment()))

    assert message =~ "no such file"
    refute_received {:applied, %{"kind" => "Secret"}}
  end

  defp ledger_deployment do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "ledger-production",
        "namespace" => "ehos-system",
        "generation" => 1
      },
      "spec" => %{
        "application" => "ledger",
        "environment" => "production",
        "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
      }
    }
  end

  # #224: a pod made before the environment holds the copy cannot pull, and a workload's first
  # rollout would stall on it.
  test "a deployment waits until the environment holds the operator's copy" do
    for {copy, said} <- [
          {{:error, :not_found}, "is not made yet"},
          {{:ok, %{"metadata" => %{"name" => "ehos-pull", "labels" => %{}}}},
           ~r/not the operator's.*delete it/},
          {{:error, :timeout},
           "ehos-pull in ehos-env-production: the Kubernetes API did not answer"}
        ] do
      mock_environment_holding(copy, self())

      assert %{"reason" => "EnvironmentNotReady", "message" => message} =
               ready(run(DeploymentController, ledger_deployment()))

      assert message =~ said
      refute_received {:created, _manifest}
      refute_received {:applied, _manifest}
    end
  end

  test "a workload's pod names it" do
    mock_environment_holding({:ok, Environment.pull_secret("production", "{}")}, self())
    mock_list_nothing()

    run(DeploymentController, ledger_deployment())

    assert_received {:applied, %{"kind" => "Deployment"} = applied}
    assert applied["spec"]["template"]["spec"]["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
  end

  # The chart's settings for environments, with `over` in place of what it names.
  defp mock_environment(over) do
    settings = struct!(Ehos.OperatorSettings.environment(), over)
    stub(Ehos.Operator.SettingsMock, :environment, fn -> settings end)
  end

  # Every write succeeds and is sent to `test` as applied; the namespace holds `pull_copy`.
  defp mock_realised(test, pull_copy \\ {:error, :not_found}) do
    KubeMock
    |> stub(:get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" -> pull_copy end)
    |> stub(:create, fn _conn, _manifest -> :ok end)
    |> stub_retired()
    |> stub(:apply, fn _conn, manifest ->
      send(test, {:applied, manifest})
      :ok
    end)
  end

  # Every environment's namespace is there, production's holding `copy` as its pull credential;
  # every write succeeds and is sent to `test`.
  defp mock_environment_holding(copy, test) do
    KubeMock
    |> stub(:get, fn
      _conn, "v1", "Namespace", nil, name ->
        {:ok,
         Environment.namespace(
           String.replace_prefix(name, "ehos-env-", ""),
           @environment_uid,
           "production"
         )}

      _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
        copy

      _conn, _api, _kind, _namespace, _name ->
        {:error, :not_found}
    end)
    |> stub(:put_finalizers, fn _conn, _object, _finalizers -> :ok end)
    |> stub(:create, fn _conn, manifest ->
      send(test, {:created, manifest})
      :ok
    end)
    |> stub(:apply, fn _conn, manifest ->
      send(test, {:applied, manifest})
      :ok
    end)
  end

  # D-175: the rule an earlier release wrote to admit every pod to a utility service's is gone.
  defp stub_retired(mock) do
    stub(mock, :delete, fn _conn, "networking.k8s.io/v1", "NetworkPolicy", _namespace, name
                           when name == "ehos-admit-same-namespace-to-services" ->
      {:error, :not_found}
    end)
  end

  defp mock_list_nothing,
    do: stub(KubeMock, :list, fn _conn, _api, _kind, _namespace, _labels -> {:ok, []} end)
end

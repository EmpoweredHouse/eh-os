defmodule Ehos.Operator.PullCredentialTest do
  # D-55: the installation's pull credential reaches the operator as a mounted file, which it
  # copies into every environment's namespace, and which every workload's pod names.
  #
  # Not async: it changes the settings every other test reads from the application's environment.
  use ExUnit.Case, async: false
  use Bonny.Axn.Test

  import Mox

  alias Ehos.Operator.{DeploymentController, Environment, EnvironmentController, KubeMock}

  @moduletag evidence: "D-55"
  @moduletag :capture_log
  @moduletag :tmp_dir

  @document ~s({"auths":{"ghcr.io":{"auth":"dXNlcjp0b2tlbg=="}}})

  # #1104: Mox may still be global for the test before this one, so the mode is made this
  # test's before it stubs, as Ehos.DataCase does.
  setup :set_mox_private
  setup :verify_on_exit!

  setup %{tmp_dir: dir} do
    path = Path.join(dir, ".dockerconfigjson")
    File.write!(path, @document)

    config = Application.get_env(:ehos, Ehos.Operator)

    Application.put_env(
      :ehos,
      Ehos.Operator,
      Keyword.update!(config, :environment, &%{&1 | pull_credential: path})
    )

    on_exit(fn -> Application.put_env(:ehos, Ehos.Operator, config) end)
    %{path: path}
  end

  defp environment do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{
        "name" => "production",
        "namespace" => "ehos-system",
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

  defp realised(test, pull_copy \\ {:error, :not_found}) do
    KubeMock
    |> stub(:get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" -> pull_copy end)
    |> stub(:create, fn _conn, _manifest -> :ok end)
    |> stub(:apply, fn _conn, manifest ->
      send(test, {:applied, manifest})
      :ok
    end)
  end

  test "an environment gets the file's credential as ehos-pull, read again on every pass", %{
    path: path
  } do
    realised(self())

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
    realised(self(), {:ok, Environment.pull_secret("production", "{}")})

    assert %{"status" => "True"} = ready(run(EnvironmentController, environment()))
    assert_received {:applied, %{"kind" => "Secret", "metadata" => %{"name" => "ehos-pull"}}}
  end

  test "a copy that cannot be read is said so, and nothing is written" do
    realised(self(), {:error, :timeout})

    assert %{"reason" => "PullCredentialNotApplied"} =
             ready(run(EnvironmentController, environment()))

    refute_received {:applied, %{"kind" => "Secret"}}
  end

  test "a Secret of that name the operator did not make is left as it is, and said so" do
    realised(self(), {:ok, %{"metadata" => %{"name" => "ehos-pull", "labels" => %{}}}})

    assert %{"reason" => "PullCredentialNotApplied", "message" => message} =
             ready(run(EnvironmentController, environment()))

    assert message =~ "is not the operator's"
    refute_received {:applied, %{"kind" => "Secret"}}
  end

  test "a file that is gone or is no credential leaves the environment not ready, saying so", %{
    path: path
  } do
    realised(self())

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
      test = self()

      KubeMock
      |> stub(:get, fn
        _conn, "v1", "Namespace", nil, name ->
          {:ok, Environment.namespace(String.replace_prefix(name, "ehos-env-", ""))}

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

      assert %{"reason" => "EnvironmentNotReady", "message" => message} =
               ready(run(DeploymentController, ledger_deployment()))

      assert message =~ said
      refute_received {:created, _manifest}
      refute_received {:applied, _manifest}
    end
  end

  test "a workload's pod names it" do
    test = self()

    KubeMock
    |> stub(:get, fn
      _conn, "v1", "Namespace", nil, name ->
        {:ok, Environment.namespace(String.replace_prefix(name, "ehos-env-", ""))}

      _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
        {:ok, Environment.pull_secret("production", "{}")}

      _conn, _api, _kind, _namespace, _name ->
        {:error, :not_found}
    end)
    |> stub(:put_finalizers, fn _conn, _object, _finalizers -> :ok end)
    |> stub(:create, fn _conn, _manifest -> :ok end)
    |> stub(:list, fn _conn, _api, _kind, _namespace, _labels -> {:ok, []} end)
    |> stub(:apply, fn _conn, manifest ->
      send(test, {:applied, manifest})
      :ok
    end)

    run(DeploymentController, ledger_deployment())

    assert_received {:applied, %{"kind" => "Deployment"} = applied}
    assert applied["spec"]["template"]["spec"]["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
  end
end

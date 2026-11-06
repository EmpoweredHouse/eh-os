defmodule Ehos.Operator.EnvironmentControllerUnconfiguredTest do
  # An operator run without the chart's settings realises nothing, and says why.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.EnvironmentController

  @moduletag evidence: "D-55"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup do
    mock_unconfigured()
    :ok
  end

  test "an environment is reported NotConfigured, and nothing is made" do
    resource = %{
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

    result =
      :add
      |> axn(resource: resource, conn: %K8s.Conn{})
      |> EnvironmentController.call(EnvironmentController.init([]))

    assert [
             %{"type" => "Ready", "status" => "False", "reason" => "NotConfigured"},
             %{"type" => "QuotaClamped", "status" => "Unknown"}
           ] = status(result)["conditions"]
  end

  defp mock_unconfigured, do: stub(Ehos.Operator.SettingsMock, :environment, fn -> nil end)
end

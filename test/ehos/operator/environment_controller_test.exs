defmodule Ehos.Operator.EnvironmentControllerTest do
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  alias Ehos.Operator.EnvironmentController

  @moduletag evidence: "D-28"

  defp environment(generation, status \\ %{}) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{
        "name" => "production",
        "namespace" => "ehos-system",
        "generation" => generation
      },
      "spec" => %{"type" => "production"},
      "status" => status
    }
  end

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> EnvironmentController.call(EnvironmentController.init([]))
  end

  test "records the generation it observed and says realising is not implemented yet" do
    result = run(:add, environment(3))

    assert status(result)["observedGeneration"] == 3
    assert [ready] = status(result)["conditions"]
    assert ready["type"] == "Ready"
    assert ready["status"] == "False"
    assert ready["reason"] == "NotImplemented"
    assert ready["observedGeneration"] == 3
    assert {:ok, _time, 0} = DateTime.from_iso8601(ready["lastTransitionTime"])
  end

  test "publishes an event saying the environment was observed" do
    assert [event] = events(run(:add, environment(1)))
    assert event.reason == "Observed"
  end

  test "keeps the status current on periodic reconciliation, without publishing an event" do
    result = run(:reconcile, environment(5, %{"observedGeneration" => 5}))

    assert [%{"reason" => "NotImplemented"}] = status(result)["conditions"]
    assert events(result) == []
  end

  test "does nothing for a generation it has already observed" do
    result = run(:modify, environment(2, %{"observedGeneration" => 2}))

    assert result.halted
    assert events(result) == []
  end

  test "writes no condition and publishes no event when an environment is deleted" do
    result = run(:delete, environment(4))

    assert events(result) == []
    refute Map.has_key?(status(result) || %{}, "conditions")
  end
end

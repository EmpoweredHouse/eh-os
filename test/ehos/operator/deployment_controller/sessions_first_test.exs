defmodule Ehos.Operator.DeploymentController.SessionsFirstTest do
  use ExUnit.Case, async: true

  alias Ehos.Operator.DeploymentController.SessionsFirst

  @spec_a %{"application" => "ledger", "deployment" => "a", "image" => "i1"}

  defp resource(spec, status),
    do: %{"metadata" => %{"generation" => 1}, "spec" => spec, "status" => status}

  test "a decision not yet available rolls out, the first one among them" do
    assert SessionsFirst.rolling_out?(resource(@spec_a, %{}))

    assert SessionsFirst.rolling_out?(
             resource(%{@spec_a | "deployment" => "b"}, %{"lastAvailable" => @spec_a})
           )
  end

  test "the decision in force, its spec written again with other domains or callers, does not" do
    again = Map.put(@spec_a, "domains", [%{"entry" => "web", "name" => "ledger.example.com"}])

    refute SessionsFirst.rolling_out?(resource(@spec_a, %{"lastAvailable" => @spec_a}))
    refute SessionsFirst.rolling_out?(resource(again, %{"lastAvailable" => @spec_a}))
  end

  test "a stalled rollout, put back or scaled to zero, does not" do
    next = %{@spec_a | "deployment" => "b"}

    refute SessionsFirst.rolling_out?(
             resource(next, %{"stalled" => 1, "lastAvailable" => @spec_a})
           )

    refute SessionsFirst.rolling_out?(resource(next, %{"stalled" => 1}))
  end

  test "with no database there is nothing to hold" do
    assert SessionsFirst.ended(%K8s.Conn{}, resource(@spec_a, %{}), nil, DateTime.utc_now()) ==
             :ok
  end
end

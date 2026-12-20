defmodule Ehos.Dev.Chart.OperatorTest do
  # The developer tools compile without eh-os (D-159), so only eh-os can show that the functions
  # `mix ehos.chart.check` reads by name still give the resources the operator writes.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Room
  alias Ehos.Dev.Chart.Operator
  alias Ehos.Operator.BusProxy
  alias Ehos.Operator.EgressProxy

  test "reads the resources of each pod the operator makes from the functions that build them" do
    assert {:ok, pods} = Operator.pods()

    assert Enum.map(pods, &{&1.beam, &1.containers}) == [
             {true, [%{"name" => "main", "resources" => Room.grants_job()}]},
             {true, [%{"name" => "main", "resources" => BusProxy.resources()}]},
             {false, [%{"name" => "main", "resources" => EgressProxy.resources()}]}
           ]
  end
end

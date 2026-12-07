defmodule Ehos.Cluster.EhosEnvironmentTest do
  # A server-side apply drops a list of type set once it is empty, and the API server then refuses
  # a status that lacks a required field. The operator writes the status that way, so each
  # required list of it is atomic (#2180). test/cluster/parked_messages_test.exs shows it in a
  # cluster, when a durable consumer's last problem clears.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.V1Alpha1.EhosEnvironment

  @moduletag evidence: "D-206"

  test "a durable consumer's problems are an atomic list, which an apply keeps when empty" do
    record =
      EhosEnvironment.manifest().schema.openAPIV3Schema.properties.status.properties.eventsDelivery.items

    assert "problems" in record.required
    assert record.properties.problems."x-kubernetes-list-type" == :atomic
  end
end

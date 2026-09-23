defmodule Ehos.Cluster.IngressTest do
  # ARCHITECTURE.md §2.5: the console is reachable from outside; health endpoints never are.
  use Ehos.ClusterCase, async: true

  test "the console answers through the ingress" do
    assert %{status: 200} = get("/")
  end

  test "health endpoints are not reachable through the ingress" do
    assert %{status: 404} = get("/health/ready")
    assert %{status: 404} = get("/health/live")
  end
end

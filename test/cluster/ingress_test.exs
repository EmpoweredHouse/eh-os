defmodule Ehos.Cluster.IngressTest do
  # The console is reachable from outside, and health endpoints never are
  # (docs/architecture/cross-cutting/properties.md, for the health endpoints).
  use Ehos.ClusterCase, async: true

  test "the console answers through the ingress" do
    assert %{status: 200} = get("/")
  end

  test "health endpoints are not reachable through the ingress" do
    for path <- ["/health/ready", "/health/live"] do
      response = get(path)

      # Traefik answers 404 too when it has no route; EHOS's answer carries its request id.
      assert response.status == 404
      assert Req.Response.get_header(response, "x-request-id") != [], "#{path}: not EHOS's 404"
    end
  end
end

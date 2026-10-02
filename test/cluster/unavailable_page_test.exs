defmodule Ehos.Cluster.UnavailablePageTest do
  # The chart's page for when EHOS is unavailable sits on the console's route as a Traefik errors
  # middleware. A middleware whose error Service has no endpoint has made the whole route invalid
  # in some Traefik versions (traefik/traefik#11078), which would take the console down with the
  # page; k3s's Traefik 3.7.8 keeps the route, and this keeps a later one honest. Nothing EHOS
  # serves through its Ingress answers 503, so with the page running nothing EHOS answers is
  # replaced.
  #
  # Not async: it stops the page's workload, which governance_stopped_test.exs needs.
  use Ehos.ClusterCase, async: false

  @page ["-n", "ehos-system", "deployment/ehos-unavailable"]

  test "the console answers, through both of its routes, while the page's workload is stopped" do
    replicas = kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @page]) |> last_line()
    kubectl!(["scale", "--replicas=0" | @page])

    try do
      kubectl!([
        "-n",
        "ehos-system",
        "wait",
        "--for=delete",
        "pod",
        "-l",
        "app.kubernetes.io/component=unavailable",
        "--timeout=2m"
      ])

      # Traefik sees the endpoints gone within a few seconds; the console must answer throughout.
      for _second <- 1..10 do
        assert {:ok, %Req.Response{status: 200}} = request("/", retry: false)
        assert {:ok, %Req.Response{status: 200}} = request("/.well-known/jwks.json", retry: false)
        Process.sleep(1_000)
      end
    after
      kubectl!(["scale", "--replicas=#{replicas}" | @page])
      kubectl!(["rollout", "status", "--timeout=2m" | @page])
    end
  end

  # Traefik reaching it is governance_stopped_test.exs's page; here, nothing else does.
  @tag :tmp_dir
  test "no pod but the ingress controller's reaches the page's workload", %{tmp_dir: dir} do
    kubectl!(["rollout", "status", "--timeout=2m" | @page])
    target = "ehos-unavailable.#{namespace()}.svc.cluster.local"

    elsewhere = "cluster-test-unavailable-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", elsewhere])
    on_exit(fn -> kubectl(["delete", "namespace", elsewhere, "--wait=false"]) end)

    # A namespace with no rules of its own: only the page's rule stands in the way.
    output = probe(elsewhere, target, 80, dir)
    assert output =~ "dns-ok"
    assert output =~ "blocked"

    # In ehos-system itself, beside it.
    assert probe(namespace(), target, 80, dir) =~ "blocked"
  end
end

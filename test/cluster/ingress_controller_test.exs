defmodule Ehos.Cluster.IngressControllerTest do
  # D-117 (#846): the ingress controller answers the internet, so it reaches the console's two
  # listeners in ehos-system and nothing else there: not EHOS's database, OpenBao or the log store.
  # #778: and only it reaches the governance plane's TLS port, whose PROXY header the governance
  # plane believes. Each connection is tried from a pod carrying Traefik's labels in its namespace,
  # as the rule selects Traefik's own, and from pods without them.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-117"
  @moduletag timeout: :timer.minutes(5)

  @controller "ehos-ingress"
  @traefik %{"app.kubernetes.io/name" => "traefik"}

  # A pod's address, never empty: a missing pod would make every refusal pass.
  defp pod_ip(ns, selector) do
    ip =
      kubectl!([
        "-n",
        ns,
        "get",
        "pod",
        "-l",
        selector,
        "-o",
        "jsonpath={.items[0].status.podIP}"
      ])
      |> last_line()

    assert ip =~ ~r/^\d+\.\d+\.\d+\.\d+$/, "no pod in #{ns} for #{selector}"
    ip
  end

  defp governance, do: pod_ip(namespace(), "app.kubernetes.io/component=governance")

  describe "what Traefik reaches in ehos-system" do
    @describetag :tmp_dir

    test "the console's TLS and plain listeners", %{tmp_dir: dir} do
      governance = governance()

      for port <- [4443, 4000] do
        output = probe(@controller, governance, port, dir, @traefik)
        assert output =~ "dns-ok"
        assert output =~ "reached", "Traefik did not reach the governance plane on #{port}"
      end
    end

    test "not EHOS's database, OpenBao or the log store", %{tmp_dir: dir} do
      for {selector, port} <- [
            {"cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary", 5432},
            {"app.kubernetes.io/component=openbao", 8200},
            {"app.kubernetes.io/component=telemetry-store", 9428}
          ] do
        output = probe(@controller, pod_ip(namespace(), selector), port, dir, @traefik)
        assert output =~ "dns-ok"
        assert output =~ "blocked", "Traefik reached #{selector} on #{port}"
      end
    end

    # The cases above are refused on the other side too; these by Traefik's own rule alone. CoreDNS
    # has no rule of its own, and Traefik reaches it on DNS's port only.
    test "nor what only its own rule closes: another port of a pod it reaches, the internet",
         %{tmp_dir: dir} do
      dns = pod_ip("kube-system", "k8s-app=kube-dns")
      assert probe(@controller, dns, 9153, dir) =~ "reached"

      output = probe(@controller, dns, 9153, dir, @traefik)
      assert output =~ "dns-ok"
      assert output =~ "blocked"
      assert probe(@controller, "1.1.1.1", 443, dir, @traefik) =~ "blocked"
    end

    test "nor the governance plane's health port", %{tmp_dir: dir} do
      assert probe(@controller, governance(), 4001, dir, @traefik) =~ "blocked"
    end
  end

  describe "who reaches the governance plane's listeners (#778)" do
    @describetag :tmp_dir

    test "no pod in another namespace, nor one beside it, nor one beside Traefik without its labels",
         %{tmp_dir: dir} do
      elsewhere = "cluster-test-ingress-#{System.unique_integer([:positive])}"
      kubectl!(["create", "namespace", elsewhere])
      on_exit(fn -> kubectl(["delete", "namespace", elsewhere, "--wait=false"]) end)

      governance = governance()

      for ns <- [elsewhere, namespace(), @controller], port <- [4443, 4000] do
        output = probe(ns, governance, port, dir)
        assert output =~ "dns-ok"
        assert output =~ "blocked", "a pod in #{ns} reached the governance plane on #{port}"
      end
    end
  end
end

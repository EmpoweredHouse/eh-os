defmodule Ehos.Cluster.DataGatewayNetworkTest do
  # D-149 (#1623): the data gateway reaches the cluster's DNS, the governance plane's internal
  # listener and the instances' PostgreSQL, and nothing else; only the ingress controller reaches
  # the gateway, and only the gateway the internal listener. Each connection is tried from inside a
  # container, as whoever ran code in it would; D-125's own rule for the governance plane is
  # governance_egress_test.exs's, unchanged.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-149"
  @moduletag timeout: :timer.minutes(3)

  defp in_container!(deployment, container, args) do
    kubectl_stdout!(
      ["--namespace", namespace(), "exec", "deploy/#{deployment}", "--container", container] ++
        ["--"] ++ args
    )
  end

  # `reached` or `blocked`: a TCP connection tried for three seconds.
  defp connect(deployment, container, host, port) do
    in_container!(deployment, container, [
      "bash",
      "-c",
      "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}'; then echo reached; else echo blocked; fi"
    ])
    |> last_line()
  end

  defp from_gateway(host, port), do: connect("ehos-gateway", "gateway", host, port)
  defp from_operator(host, port), do: connect("ehos-operator", "operator", host, port)

  defp instance, do: pod_ip!("ehos-data", "cnpg.io/cluster=shared,cnpg.io/instanceRole=primary")
  defp governance, do: pod_ip!(namespace(), "app.kubernetes.io/component=governance")
  defp gateway, do: pod_ip!(namespace(), "app.kubernetes.io/component=gateway")

  describe "from a gateway pod" do
    test "an instance's PostgreSQL and the internal listener are reached" do
      assert from_gateway(instance(), 5432) == "reached"
      assert from_gateway(governance(), 4444) == "reached"
    end

    test "an instance's manager, the console's listeners, OpenBao and the API server are not" do
      openbao = pod_ip!(namespace(), "app.kubernetes.io/component=openbao")

      assert from_gateway(instance(), 8000) == "blocked"
      assert from_gateway(governance(), 4000) == "blocked"
      assert from_gateway(governance(), 4443) == "blocked"
      assert from_gateway(openbao, 8200) == "blocked"
      assert from_gateway("kubernetes.default.svc.cluster.local", 443) == "blocked"
    end

    test "no public address" do
      assert from_gateway("1.1.1.1", 443) == "blocked"
    end
  end

  describe "into the gateway and the internal listener" do
    setup do
      dir = Path.join(System.tmp_dir!(), "ehos-gateway-net-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      %{dir: dir}
    end

    # A pod of EHOS's image in ehos-system, which no rule of its own holds in: only the gateway's
    # and the governance plane's rules for connections in can refuse it.
    test "a pod that is neither the ingress controller's nor the gateway's reaches neither", c do
      assert probe(namespace(), gateway(), 8443, c.dir) =~ "blocked"
      assert probe(namespace(), governance(), 4444, c.dir) =~ "blocked"
    end

    test "the operator, whose own rule holds it in, reaches neither" do
      assert from_operator(gateway(), 8443) == "blocked"
      assert from_operator(governance(), 4444) == "blocked"
    end
  end
end

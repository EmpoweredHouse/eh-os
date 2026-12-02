defmodule Ehos.Cluster.DataGatewayNetworkTest do
  # D-149 (#1623): the data gateway reaches the cluster's DNS, the governance plane's internal
  # listener and the data relay, and nothing else; only the ingress controller reaches the gateway,
  # and only the gateway the internal listener. D-194 (#1707): the relay reaches the instances'
  # PostgreSQL, and nothing else of theirs; only the gateway reaches the relay. Each connection is tried from inside a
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

  # The relay's own pod by name: a test's stand-in for it carries the Deployment's labels too.
  defp from_relay(host, port),
    do:
      kubectl_stdout!(
        ["--namespace", "ehos-data", "exec", relay_pod(), "--container", "relay", "--"] ++
          [
            "bash",
            "-c",
            "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}'; then echo reached; else echo blocked; fi"
          ]
      )
      |> last_line()

  defp from_operator(host, port), do: connect("ehos-operator", "operator", host, port)

  defp instance, do: pod_ip!("ehos-data", "cnpg.io/cluster=shared,cnpg.io/instanceRole=primary")
  defp governance, do: pod_ip!(namespace(), "app.kubernetes.io/component=governance")
  defp gateway, do: pod_ip!(namespace(), "app.kubernetes.io/component=gateway")
  defp relay, do: pod_ip!("ehos-data", relay_selector())

  defp relay_pod do
    kubectl_stdout!(
      ["--namespace", "ehos-data", "get", "pods", "-l", relay_selector()] ++
        ["--field-selector=status.phase=Running", "-o", "jsonpath={.items[0].metadata.name}"]
    )
    |> last_line()
  end

  describe "from a gateway pod" do
    test "the relay and the internal listener are reached" do
      assert from_gateway(relay(), 5433) == "reached"
      assert from_gateway(governance(), 4444) == "reached"
    end

    @tag evidence: "D-194"
    test "an instance, its manager, the console's listeners, OpenBao and the API server are not" do
      openbao = pod_ip!(namespace(), "app.kubernetes.io/component=openbao")

      assert from_gateway(instance(), 5432) == "blocked"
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

  describe "from a relay pod" do
    @describetag evidence: "D-194"

    test "an instance's PostgreSQL is reached" do
      assert from_relay(instance(), 5432) == "reached"
    end

    test "an instance's manager, the governance plane, the API server and the internet are not" do
      assert from_relay(instance(), 8000) == "blocked"
      assert from_relay(governance(), 4444) == "blocked"
      assert from_relay("kubernetes.default.svc.cluster.local", 443) == "blocked"
      assert from_relay("1.1.1.1", 443) == "blocked"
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
      assert probe(namespace(), gateway(), 8443, c.dir, %{}, until_blocked: true) =~ "blocked"
      assert probe(namespace(), governance(), 4444, c.dir, %{}, until_blocked: true) =~ "blocked"
    end

    test "the operator, whose own rule holds it in, reaches neither" do
      assert from_operator(gateway(), 8443) == "blocked"
      assert from_operator(governance(), 4444) == "blocked"
    end

    # D-194: a pod in ehos-data that is not the gateway's, as a provisioning Job's would be,
    # reaches no relay.
    @tag evidence: "D-194"
    test "a pod in ehos-data that is not the gateway's reaches no relay", c do
      assert probe("ehos-data", relay(), 5433, c.dir, %{}, until_blocked: true) =~ "blocked"
    end
  end
end

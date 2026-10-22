defmodule Ehos.Cluster.OperatorNetworkTest do
  # #910: the operator connects only to what it uses, DNS, the API server and OpenBao, so whoever
  # ran code in it could send what it reads nowhere else. Each connection is tried from inside its
  # own container, as whoever ran code in it would.
  use Ehos.ClusterCase, async: true

  @moduletag timeout: :timer.minutes(3)

  # `reached` or `blocked`: a TCP connection tried for three seconds.
  defp connect(host, port) do
    kubectl!(
      ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"] ++
        [
          "--",
          "bash",
          "-c",
          "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}' 2>/dev/null; then echo reached; else echo blocked; fi"
        ]
    )
    |> last_line()
  end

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

  test "it reaches the API server and OpenBao, which it watches and reads" do
    openbao = pod_ip(namespace(), "app.kubernetes.io/component=openbao")

    assert connect("kubernetes.default.svc.cluster.local", 443) == "reached"
    assert connect(openbao, 8200) == "reached"
  end

  test "no public address, on 443 or another port" do
    assert connect("1.1.1.1", 443) == "blocked"
    assert connect("1.1.1.1", 80) == "blocked"
  end

  test "not the cloud's metadata service, nor the node's kubelet" do
    node =
      kubectl!([
        "get",
        "nodes",
        "-o",
        "jsonpath={.items[0].status.addresses[?(@.type==\"InternalIP\")].address}"
      ])
      |> last_line()

    assert connect("169.254.169.254", 80) == "blocked"
    assert connect(node, 10_250) == "blocked"
  end

  test "not the pods of EHOS's namespace it does not use, nor another namespace's" do
    governance = pod_ip(namespace(), "app.kubernetes.io/component=governance")

    database =
      pod_ip(namespace(), "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary")

    traefik = pod_ip("ehos-ingress", "app.kubernetes.io/name=traefik")

    assert connect(governance, 4000) == "blocked"
    assert connect(database, 5432) == "blocked"
    assert connect(traefik, 8000) == "blocked"
  end
end

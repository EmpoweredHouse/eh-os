defmodule Ehos.Cluster.OperatorNetworkTest do
  # #910: the operator connects directly only to what it uses, DNS, the API server and OpenBao.
  # Each connection is tried from inside its own container, as whoever ran code in it would; what
  # it can still do through an environment it writes in is #912's.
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

  # Each refusal below is the operator's rule's alone: Traefik and CoreDNS have no rule of their own
  # that admits or refuses it, and CoreDNS answers it on 53, which the rule names, not on 9153.
  test "not another namespace's pods, CoreDNS but on its DNS port included" do
    traefik = pod_ip("ehos-ingress", "app.kubernetes.io/name=traefik")
    coredns = pod_ip("kube-system", "k8s-app=kube-dns")

    assert connect(traefik, 8000) == "blocked"
    assert connect(coredns, 9153) == "blocked"
    assert connect(coredns, 53) == "reached"
  end

  # A DNS question for the API server's name, sent over UDP: an answer of any kind is a reached
  # address. CoreDNS answers it itself, asking no one upstream. `dd` sends it in one datagram:
  # `printf` writes it in pieces. A refusal makes `head` say so on stderr, which `kubectl!` merges
  # into the output in any order, so the script's stderr goes nowhere (#930).
  defp ask_over_udp(host) do
    kubectl!(
      ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"] ++
        [
          "--",
          "bash",
          "-c",
          "exec 2>/dev/null; exec 3<>/dev/udp/#{host}/53; " <>
            "printf '\\x12\\x34\\x01\\x00\\x00\\x01\\x00\\x00\\x00\\x00\\x00\\x00" <>
            "\\x0akubernetes\\x07default\\x03svc\\x07cluster\\x05local\\x00\\x00\\x01\\x00\\x01' | " <>
            "dd bs=512 count=1 iflag=fullblock status=none >&3; " <>
            "if timeout 3 head -c 1 <&3 >/dev/null; then echo reached; else echo blocked; fi"
        ]
    )
    |> last_line()
  end

  # CoreDNS's answer shows the probe can say `reached`: its `blocked` is the rule's, not a broken
  # probe's.
  test "no address outside over UDP, DNS asked of 1.1.1.1 directly included" do
    coredns = pod_ip("kube-system", "k8s-app=kube-dns")

    assert ask_over_udp(coredns) == "reached"
    assert ask_over_udp("1.1.1.1") == "blocked"
  end
end

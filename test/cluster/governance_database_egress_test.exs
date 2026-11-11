defmodule Ehos.Cluster.GovernanceDatabaseEgressTest do
  # #1483: the network rule of the governance database admits, out of its instances, DNS, the API
  # server and its own instances. These tests show that the primary reaches the API server and no
  # public address on 443 or 80, nor the cloud's metadata service. DNS's names (G-1) stay a way
  # out. Tried from inside the primary's own container.
  use Ehos.ClusterCase, async: true

  @moduletag timeout: :timer.minutes(2)

  setup do
    primary =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "pods",
        "--selector",
        "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary",
        "-o",
        "jsonpath={.items[0].metadata.name}"
      ])
      |> last_line()

    %{primary: primary}
  end

  test "it reaches the API server", %{primary: primary} do
    assert connect(primary, "kubernetes.default.svc.cluster.local", 443) == "reached"
  end

  test "it reaches no public address, nor the cloud's metadata service", %{primary: primary} do
    assert connect(primary, "1.1.1.1", 443) == "blocked"
    assert connect(primary, "1.1.1.1", 80) == "blocked"
    assert connect(primary, "169.254.169.254", 80) == "blocked"
  end

  # `reached` or `blocked`: a TCP connection tried for three seconds from the instance's container.
  defp connect(pod, host, port) do
    kubectl_stdout!([
      "-n",
      namespace(),
      "exec",
      pod,
      "-c",
      "postgres",
      "--",
      "bash",
      "-c",
      "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}'; then echo reached; else echo blocked; fi"
    ])
    |> last_line()
  end
end

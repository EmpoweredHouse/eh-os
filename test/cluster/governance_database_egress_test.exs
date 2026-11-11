defmodule Ehos.Cluster.GovernanceDatabaseEgressTest do
  # #1483: whoever runs code in an instance of the governance database reaches DNS, the API server
  # and the database's own instances, and no host outside, so cannot send the audit record, the
  # people or their roles out. Tried from inside the primary's own container.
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

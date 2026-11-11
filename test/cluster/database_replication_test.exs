defmodule Ehos.Cluster.DatabaseReplicationTest do
  # #1491: a database the chart keeps still replicates under its own network rule when it runs
  # more than one instance. Each rule admits traffic between the database's own instances
  # (governance-db.yaml, data.yaml), which a replica's join and its streaming need; the cluster runs
  # one instance of each, so this test adds a second, sees it stream from the primary, and takes it
  # away again. It holds that the rules admit replication, not that they admit every port.
  #
  # Not async: while a replica joins, CloudNativePG reports the Cluster as not healthy, which the
  # async tests of these databases would see. ExUnit runs every async module before the first that
  # is not.
  use Ehos.ClusterCase, async: false

  # A replica's volume, its copy of the primary, and the scale back, each waited for: the sum of
  # the waits below, so that a stall fails with the wait's own message.
  @moduletag timeout: :timer.minutes(18)

  # D-60 is the governance database's rule, D-54 the data instances'.
  for {ns, cluster, record} <- [
        {Ehos.Cluster.namespace(), "ehos-governance-db", "D-60"},
        {"ehos-data", "trial", "D-54"}
      ] do
    @ns ns
    @cluster cluster

    @tag evidence: record
    test "#{cluster} streams to a second instance" do
      ns = @ns

      # Waited for, so that a failure here leaves the next module a healthy database.
      on_exit(fn ->
        scale(ns, @cluster, 1)
        await_healthy(ns, @cluster, 1)
      end)

      await_healthy(ns, @cluster, 1)
      scale(ns, @cluster, 2)
      await_healthy(ns, @cluster, 2)

      primary = primary!(ns, @cluster)

      states =
        await("a replica of #{@cluster} did not stream", 120, fn ->
          case replication(ns, primary) do
            [_ | _] = states -> if Enum.all?(states, &(&1 == "streaming")), do: states
            [] -> nil
          end
        end)

      assert states == ["streaming"]

      scale(ns, @cluster, 1)
      await_healthy(ns, @cluster, 1)
    end
  end

  defp scale(ns, cluster, instances) do
    kubectl!([
      "-n",
      ns,
      "patch",
      "cluster",
      cluster,
      "--type",
      "merge",
      "--patch",
      Jason.encode!(%{"spec" => %{"instances" => instances}})
    ])
  end

  # Healthy, with `instances` ready: CloudNativePG says it only once each replica has joined.
  defp await_healthy(ns, cluster, instances) do
    await("#{cluster} was not healthy with #{instances} ready", 300, fn ->
      status =
        kubectl!([
          "-n",
          ns,
          "get",
          "cluster",
          cluster,
          "-o",
          "jsonpath={.status.phase}/{.status.readyInstances}"
        ])
        |> last_line()

      status == "Cluster in healthy state/#{instances}"
    end)
  end

  defp primary!(ns, cluster) do
    kubectl!([
      "-n",
      ns,
      "get",
      "cluster",
      cluster,
      "-o",
      "jsonpath={.status.currentPrimary}"
    ])
    |> last_line()
  end

  # As the instance's own superuser, over its local socket, which CloudNativePG keeps for itself.
  defp replication(ns, primary) do
    kubectl_stdout!([
      "-n",
      ns,
      "exec",
      primary,
      "-c",
      "postgres",
      "--",
      "psql",
      "-tAc",
      "SELECT state FROM pg_stat_replication"
    ])
    |> String.split("\n", trim: true)
  end
end

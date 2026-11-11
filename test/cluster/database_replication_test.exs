defmodule Ehos.Cluster.DatabaseReplicationTest do
  # #1491: a database the chart keeps still replicates under its own network rule when it runs
  # more than one instance. Each rule admits every port between the database's own instances
  # (governance-db.yaml, data.yaml); the cluster runs one instance of each, so this test adds a
  # second, sees it stream from the primary, and takes it away again.
  #
  # Not async: while a replica joins, CloudNativePG reports the Cluster as not healthy, which the
  # async tests of these databases would see. ExUnit runs every async module before the first that
  # is not.
  use Ehos.ClusterCase, async: false

  @moduletag evidence: "D-60"
  # A replica's volume, its copy of the primary, and the scale back, each waited for.
  @moduletag timeout: :timer.minutes(8)

  for {ns, cluster} <- [{:governance, "ehos-governance-db"}, {"ehos-data", "trial"}] do
    @ns ns
    @cluster cluster

    test "#{cluster} streams to a second instance" do
      ns = if @ns == :governance, do: namespace(), else: @ns
      on_exit(fn -> scale(ns, @cluster, 1) end)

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

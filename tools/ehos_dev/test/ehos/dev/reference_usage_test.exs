defmodule Ehos.Dev.ReferenceUsageTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.ReferenceUsage.Cgroup
  alias Ehos.Dev.ReferenceUsage.Pods
  alias Ehos.Dev.ReferenceUsage.Report

  doctest Cgroup
  doctest Pods

  setup :verify_on_exit!

  @mib 1_048_576
  @governance "11111111-2222-3333-4444-555555555555"
  @governance_new "66666666-7777-8888-9999-000000000000"
  @shared "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  @preview "abababab-cdcd-efef-0101-232323232323"

  describe "reading the node's cgroups" do
    test "reads the node, k3s, and each pod by its UID, whatever its QoS class" do
      output =
        block("/sys/fs/cgroup", 3_000 * @mib, 1_000 * @mib, 200 * @mib, 9_000_000, "0-1") <>
          block("/sys/fs/cgroup/k3s", 600 * @mib, 400 * @mib, 50 * @mib, 2_000_000, "0-1") <>
          block(
            "/sys/fs/cgroup/kubepods/burstable/pod#{@governance}",
            130 * @mib,
            100 * @mib,
            10 * @mib,
            500,
            "0-1"
          ) <>
          block(
            "/sys/fs/cgroup/kubepods/pod#{String.replace(@shared, "-", "_")}",
            90 * @mib,
            40 * @mib,
            0,
            70,
            "0,1"
          )

      assert {:ok, readings} = Cgroup.parse(output)

      assert readings.node == %{
               working_set: 2_800 * @mib,
               anon: 1_000 * @mib,
               cpu_usec: 9_000_000,
               cpus: 2
             }

      assert readings.k3s.working_set == 550 * @mib

      assert readings.pods == %{
               @governance => %{working_set: 120 * @mib, anon: 100 * @mib, cpu_usec: 500, cpus: 2},
               @shared => %{working_set: 90 * @mib, anon: 40 * @mib, cpu_usec: 70, cpus: 2}
             }
    end

    test "leaves out a pod that ended while it was read" do
      output =
        block("/sys/fs/cgroup", 3_000, 1_000, 200, 9, "0-1") <>
          "== /sys/fs/cgroup/kubepods/besteffort/pod#{@preview}\ncurrent 100\n"

      assert {:ok, %{pods: pods}} = Cgroup.parse(output)
      assert pods == %{}
    end

    test "refuses an output without the node's own cgroup" do
      assert Cgroup.parse("cat: /sys/fs/cgroup/memory.current: No such file\n") ==
               {:error, "the node's container shows no cgroup v2 at /sys/fs/cgroup"}
    end

    test "reads through docker exec into the node's container, and says why it could not" do
      expect(CommandRunnerMock, :run, fn "docker",
                                         [
                                           "exec",
                                           "k3d-ehos-reference-server-0",
                                           "sh",
                                           "-c",
                                           script
                                         ] ->
        assert script =~ "cpuset.cpus.effective"
        {block("/sys/fs/cgroup", 30, 10, 5, 1, "0-1"), 0}
      end)

      assert {:ok, %{node: %{working_set: 25}}} =
               Cgroup.read(CommandRunnerMock, "k3d-ehos-reference-server-0")

      expect(CommandRunnerMock, :run, fn "docker", _args -> {"Error: No such container\n", 1} end)

      assert Cgroup.read(CommandRunnerMock, "gone") ==
               {:error, "reading the node's cgroups failed (1):\nError: No such container\n"}

      expect(CommandRunnerMock, :run, fn "docker", _args -> {:error, :not_found} end)
      assert Cgroup.read(CommandRunnerMock, "gone") == {:error, "`docker` is not installed"}
    end
  end

  describe "naming the pods" do
    test "reads each pod's namespace, workload, making and readiness, after kubectl's warnings" do
      json =
        Jason.encode!(%{
          "items" => [
            pod_item(
              @governance,
              "ehos-system",
              "ehos-governance-7d9f-x2k4p",
              [%{"kind" => "ReplicaSet", "name" => "ehos-governance-7d9f"}],
              "2026-12-15T10:00:00Z",
              "2026-12-15T10:00:40Z"
            ),
            pod_item(
              @shared,
              "ehos-data",
              "shared-1",
              [%{"kind" => "Cluster", "name" => "shared"}],
              "2026-12-15T09:00:00Z",
              nil
            )
          ]
        })

      stub(CommandRunnerMock, :run, fn "kubectl", ["--context", "k3d-ehos-reference" | _rest] ->
        {"Warning: something deprecated\n" <> json, 0}
      end)

      assert {:ok, pods} = Pods.list(CommandRunnerMock, "k3d-ehos-reference")

      assert pods[@governance] == %{
               namespace: "ehos-system",
               name: "ehos-governance-7d9f-x2k4p",
               workload: "ehos-governance",
               created: ~U[2026-12-15 10:00:00Z],
               ready: ~U[2026-12-15 10:00:40Z]
             }

      assert %{workload: "shared", ready: nil} = pods[@shared]
    end

    test "says when kubectl answers something else" do
      stub(CommandRunnerMock, :run, fn "kubectl", _args -> {"The connection was refused\n", 1} end)

      assert Pods.list(CommandRunnerMock, "k3d-ehos-reference") ==
               {:error, "listing the pods failed (1):\nThe connection was refused\n"}

      assert Pods.parse("not json") ==
               {:error, "kubectl listed the pods in a form this does not read"}
    end
  end

  describe "summarizing the samples" do
    setup do
      governance =
        pod("ehos-system", "ehos-governance", ~U[2026-12-15 09:00:00Z], ~U[2026-12-15 09:00:30Z])

      shared = pod("ehos-data", "shared", ~U[2026-12-15 09:00:00Z], ~U[2026-12-15 09:00:10Z])

      # Made in the upgrade, 2 seconds before the sample that first saw it, ready 32 seconds later.
      restarted =
        pod("ehos-system", "ehos-governance", ~U[2026-12-15 10:00:08Z], ~U[2026-12-15 10:00:40Z])

      samples = [
        sample(~U[2026-12-15 10:00:00Z], "steady", node(2_000, 0), %{
          @governance => {governance, reading(100, 80, 1_000_000)},
          @shared => {shared, reading(60, 20, 0)}
        }),
        sample(~U[2026-12-15 10:00:05Z], "steady", node(2_100, 500_000), %{
          @governance => {governance, reading(140, 90, 1_250_000)},
          @shared => {shared, reading(70, 25, 50_000)}
        }),
        # The new pod's first 2 s of CPU were 0.8 cores; with the old one gone in the next sample.
        sample(~U[2026-12-15 10:00:10Z], "upgrade", node(2_400, 2_000_000), %{
          @governance => {governance, reading(150, 95, 1_500_000)},
          @governance_new => {restarted, reading(180, 160, 1_600_000)},
          @shared => {shared, reading(70, 25, 100_000)}
        }),
        sample(~U[2026-12-15 10:01:10Z], "upgrade", node(2_200, 14_000_000), %{
          @governance_new => {restarted, reading(110, 90, 7_600_000)},
          @shared => {shared, reading(65, 25, 700_000)}
        })
      ]

      %{samples: samples}
    end

    test "gives each workload the peak of any one of its pods, its start included", %{
      samples: samples
    } do
      %{"pods" => [shared, governance]} = Report.summarize(samples, "upgrade")

      assert governance["namespace"] == "ehos-system"
      assert governance["workload"] == "ehos-governance"
      assert governance["peak_working_set_mib"] == 180
      assert governance["peak_anon_mib"] == 160
      assert governance["replicas"] == 1
      assert governance["pods_seen"] == 2
      assert governance["allowed_cpus"] == [2]
      assert shared["peak_working_set_mib"] == 70
    end

    test "gives the mean CPU of one pod, over the times between its samples", %{samples: samples} do
      %{"pods" => [shared, governance]} = Report.summarize(samples, "upgrade")

      # Old pod: 500 000 µs over 10 s; new pod: 6 000 000 µs over 60 s; 6 500 000 µs over 70 s.
      assert governance["mean_cpu_millicores"] == 93
      # 700 000 µs over 70 s.
      assert shared["mean_cpu_millicores"] == 10
    end

    test "gives the CPU of a pod's first minute from its making, and its seconds to be ready", %{
      samples: samples
    } do
      %{"pods" => [shared, governance]} = Report.summarize(samples, "upgrade")

      # The last sample within its first minute is the first, 2 s after its making: 1.6 s of CPU.
      assert governance["start_cpu_millicores"] == 800
      assert governance["ready_seconds"] == [32]
      assert shared["start_cpu_millicores"] == nil
      assert shared["ready_seconds"] == []
    end

    test "gives the node's peak, mean and highest one-minute CPU, and its memory per phase", %{
      samples: samples
    } do
      summary = Report.summarize(samples, "upgrade")

      assert summary["node"] == %{
               "peak_working_set_mib" => 2_400,
               "peak_anon_mib" => 1_200,
               "mean_cpu_millicores" => 200,
               # From 10:00:00 to 10:01:10, the first sample a minute or more later: 14 s over 70 s;
               # from 10:00:05: 13.5 s over 65 s; from 10:00:10: 12 s over 60 s.
               "peak_minute_cpu_millicores" => 208
             }

      assert summary["k3s"] == nil

      assert [
               %{
                 "name" => "steady",
                 "node_peak_working_set_mib" => 2_100,
                 "node_mean_cpu_millicores" => 100
               },
               %{
                 "name" => "upgrade",
                 "node_peak_working_set_mib" => 2_400,
                 "node_mean_cpu_millicores" => 200
               }
             ] = summary["phases"]
    end
  end

  test "gives the node's increase with one more ephemeral environment, and its pods' peak" do
    preview = pod("ledger-preview", "ledger", ~U[2026-12-15 10:05:00Z], ~U[2026-12-15 10:05:30Z])

    samples = [
      sample(~U[2026-12-15 10:00:00Z], "settle", node(3_000, 0), %{}),
      sample(~U[2026-12-15 10:01:00Z], "settle", node(2_000, 0), %{}),
      sample(~U[2026-12-15 10:01:30Z], "settle", node(2_100, 0), %{}),
      sample(~U[2026-12-15 10:06:00Z], "ephemeral", node(2_500, 0), %{
        @preview => {preview, reading(260, 200, 0)}
      }),
      sample(~U[2026-12-15 10:07:00Z], "ephemeral", node(2_300, 0), %{
        @preview => {preview, reading(240, 200, 0)}
      })
    ]

    # The last minute of each: (2 000 + 2 100) / 2 before, (2 500 + 2 300) / 2 with it.
    assert Report.ephemeral(samples, "settle", "ephemeral", "ledger-preview") == %{
             "namespace" => "ledger-preview",
             "node_increase_mib" => 350,
             "pods_peak_working_set_mib" => 260
           }

    assert Report.ephemeral(samples, "settle", "missing", "ledger-preview")["node_increase_mib"] ==
             nil
  end

  describe "the file" do
    test "numbers each run it adds, under its schema" do
      assert {:ok, file} = Report.add_run(nil, %{"date" => "2026-12-15"})

      assert file == %{
               "schema" => "ehos.reference_usage/v1",
               "runs" => [%{"date" => "2026-12-15", "number" => 1}]
             }

      assert {:ok, %{"runs" => [_first, %{"number" => 2, "date" => "2026-12-16"}]}} =
               Report.add_run(file, %{"date" => "2026-12-16"})

      assert file |> Jason.encode!() |> Jason.decode!() == file
    end

    test "refuses to add a run to a file of another schema" do
      assert Report.add_run(%{"schema" => "something/v0", "runs" => []}, %{}) ==
               {:error,
                "the file is not of the schema ehos.reference_usage/v1; move it away, or pass --new"}
    end
  end

  test "prints a run as a table, a row for each workload, the node and k3s" do
    run = %{
      "pods" => [
        %{
          "namespace" => "ehos-system",
          "workload" => "ehos-governance",
          "replicas" => 1,
          "peak_working_set_mib" => 180,
          "peak_anon_mib" => 160,
          "mean_cpu_millicores" => 93,
          "start_cpu_millicores" => 800,
          "allowed_cpus" => [2],
          "ready_seconds" => [32]
        }
      ],
      "node" => %{
        "peak_working_set_mib" => 2400,
        "peak_anon_mib" => 1200,
        "mean_cpu_millicores" => 200,
        "peak_minute_cpu_millicores" => 208
      },
      "k3s" => nil,
      "ephemeral" => %{"node_increase_mib" => 350, "pods_peak_working_set_mib" => 260}
    }

    table = Report.table(run)
    assert table =~ ~r/^pod\s+replicas\s+peak MiB/
    assert table =~ ~r/ehos-system\/ehos-governance\s+1\s+180\s+160\s+93\s+800\s+2\s+32/
    assert table =~ ~r/node\s+2400\s+1200\s+200\s+peak minute 208/

    assert table =~
             "One more ephemeral environment: the node held 350 MiB more; its pods 260 MiB."
  end

  defp block(path, current, anon, inactive, usec, cpus) do
    """
    == #{path}
    current #{current}
    anon #{anon}
    inactive_file #{inactive}
    usage_usec #{usec}
    cpus #{cpus}
    """
  end

  defp pod_item(uid, namespace, name, owners, created, ready) do
    conditions =
      if ready,
        do: [%{"type" => "Ready", "status" => "True", "lastTransitionTime" => ready}],
        else: []

    %{
      "metadata" => %{
        "uid" => uid,
        "namespace" => namespace,
        "name" => name,
        "ownerReferences" => owners,
        "creationTimestamp" => created
      },
      "status" => %{"conditions" => conditions}
    }
  end

  defp pod(namespace, workload, created, ready),
    do: %{
      namespace: namespace,
      name: workload <> "-x",
      workload: workload,
      created: created,
      ready: ready
    }

  defp reading(working_set_mib, anon_mib, usec),
    do: %{working_set: working_set_mib * @mib, anon: anon_mib * @mib, cpu_usec: usec, cpus: 2}

  defp node(working_set_mib, usec), do: reading(working_set_mib, div(working_set_mib, 2), usec)

  defp sample(at, phase, node, pods) do
    %{
      at: at,
      phase: phase,
      readings: %{node: node, k3s: nil, pods: Map.new(pods, fn {uid, {_pod, r}} -> {uid, r} end)},
      pods: Map.new(pods, fn {uid, {pod, _r}} -> {uid, pod} end)
    }
  end
end

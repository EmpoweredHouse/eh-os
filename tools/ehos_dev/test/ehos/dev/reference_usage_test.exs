defmodule Ehos.Dev.ReferenceUsageTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.Cluster
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EnvironmentMock
  alias Ehos.Dev.ReferenceUsage
  alias Ehos.Dev.ReferenceUsage.Cgroup
  alias Ehos.Dev.ReferenceUsage.Console
  alias Ehos.Dev.ReferenceUsage.Pods
  alias Ehos.Dev.ReferenceUsage.Report
  alias Ehos.Dev.ReferenceUsage.Sampler
  alias Ehos.Dev.ReferenceUsage.Scenario
  alias Ehos.Dev.ReferenceUsage.Terminal
  alias Ehos.Dev.ReferenceUsage.Traffic
  alias Mix.Tasks.Ehos.ReferenceUsage, as: ReferenceUsageTask

  doctest Cgroup
  doctest Pods
  doctest ReferenceUsage
  doctest Report
  doctest Traffic

  @moduletag :tmp_dir

  setup :verify_on_exit!

  @mib 1_048_576

  defp pulls do
    stub(EnvironmentMock, :get, fn
      "GHCR_USERNAME" -> "someone"
      "GHCR_TOKEN" -> "a-token"
    end)
  end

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

    test "reads through docker exec into the node's container, in time, and says why it could not" do
      expect(CommandRunnerMock, :run_bounded, fn "docker",
                                                 [
                                                   "exec",
                                                   "k3d-ehos-reference-server-0",
                                                   "sh",
                                                   "-c",
                                                   script
                                                 ],
                                                 15_000 ->
        assert script =~ "cpuset.cpus.effective"
        assert script =~ "times"
        {block("/sys/fs/cgroup", 30, 10, 5, 1, "0-1"), 0}
      end)

      assert {:ok, %{node: %{working_set: 25}}} =
               Cgroup.read(CommandRunnerMock, "k3d-ehos-reference-server-0", 15_000)

      expect(CommandRunnerMock, :run_bounded, fn "docker", _args, _timeout ->
        {"Error: No such container\n", 1}
      end)

      assert Cgroup.read(CommandRunnerMock, "gone", 15_000) ==
               {:error, "reading the node's cgroups failed (1):\nError: No such container\n"}

      expect(CommandRunnerMock, :run_bounded, fn "docker", _args, _timeout ->
        {:error, :not_found}
      end)

      assert Cgroup.read(CommandRunnerMock, "gone", 15_000) ==
               {:error, "`docker` is not installed"}

      expect(CommandRunnerMock, :run_bounded, fn "docker", _args, _timeout ->
        {:error, :timeout}
      end)

      assert Cgroup.read(CommandRunnerMock, "hung", 15_000) ==
               {:error, "reading the node's cgroups took more than 15000 ms"}
    end

    test "reads the CPU the reading itself used, when its shell printed it" do
      node = block("/sys/fs/cgroup", 30, 10, 5, 1, "0-1")

      assert {:ok, %{sampler_cpu_usec: 45_000}} =
               Cgroup.parse(node <> "== sampler\n0m0.010s 0m0.020s\n0m0.005s 0m0.010s\n")

      assert {:ok, %{sampler_cpu_usec: nil}} = Cgroup.parse(node)
      assert {:ok, %{sampler_cpu_usec: nil}} = Cgroup.parse(node <> "== sampler\nsh: times\n")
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

      stub(CommandRunnerMock, :run_bounded, fn "kubectl",
                                               ["--context", "k3d-ehos-reference" | _rest],
                                               15_000 ->
        {"Warning: something deprecated\n" <> json, 0}
      end)

      assert {:ok, pods} = Pods.list(CommandRunnerMock, "k3d-ehos-reference", 15_000)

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
      stub(CommandRunnerMock, :run_bounded, fn "kubectl", _args, _timeout ->
        {"The connection was refused\n", 1}
      end)

      assert Pods.list(CommandRunnerMock, "k3d-ehos-reference", 15_000) ==
               {:error, "listing the pods failed (1):\nThe connection was refused\n"}

      assert Pods.parse("not json") ==
               {:error, "kubectl listed the pods in a form this does not read"}

      stub(CommandRunnerMock, :run_bounded, fn "kubectl", _args, _timeout ->
        {:error, :not_found}
      end)

      assert Pods.list(CommandRunnerMock, "k3d-ehos-reference", 15_000) ==
               {:error, "`kubectl` is not installed"}

      stub(CommandRunnerMock, :run_bounded, fn "kubectl", _args, _timeout ->
        {:error, :timeout}
      end)

      assert Pods.list(CommandRunnerMock, "k3d-ehos-reference", 15_000) ==
               {:error, "listing the pods took more than 15000 ms"}
    end

    test "leaves out the making and readiness of a pod that says neither" do
      pending = %{
        "metadata" => %{"uid" => "u1", "namespace" => "ehos", "name" => "job-x"},
        "status" => %{"conditions" => [%{"type" => "Ready", "status" => "False"}]}
      }

      unread = %{
        "metadata" => %{
          "uid" => "u2",
          "namespace" => "ehos",
          "name" => "job-y",
          "creationTimestamp" => "yesterday"
        },
        "status" => %{}
      }

      assert {:ok, %{"u1" => first, "u2" => second}} =
               Pods.parse(Jason.encode!(%{"items" => [pending, unread]}))

      assert %{workload: "job-x", created: nil, ready: nil} = first
      assert %{workload: "job-y", created: nil, ready: nil} = second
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
      # Three readings after the first, 70 ms of CPU each, over 70 s.
      assert summary["sampler"] == %{"mean_cpu_millicores" => 3}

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
      "sampler" => %{"mean_cpu_millicores" => 3},
      "ephemeral" => %{"node_increase_mib" => 350, "pods_peak_working_set_mib" => 260}
    }

    table = Report.table(run)
    assert table =~ ~r/^pod\s+replicas\s+peak MiB/
    assert table =~ ~r/ehos-system\/ehos-governance\s+1\s+180\s+160\s+93\s+800\s+2\s+32/
    assert table =~ ~r/node\s+2400\s+1200\s+200\s+peak minute 208/

    assert table =~
             "The node's CPU includes the sampler's own reading of the cgroups: " <>
               "3 millicores on average."

    assert table =~
             "One more ephemeral environment: the node held 350 MiB more; its pods 260 MiB."
  end

  describe "the cluster" do
    test "is the local cluster's k3d configuration with its own name, registry, subnet and memory" do
      local = YamlElixir.read_from_file!(Cluster.config_file())
      config = ReferenceUsage.k3d_config(local, "6g")

      assert config["metadata"]["name"] == "ehos-reference"

      assert config["registries"]["create"] == %{
               "name" => "k3d-ehos-reference-registry.localhost",
               "host" => "127.0.0.1",
               "hostPort" => "5112"
             }

      assert config["subnet"] == "10.249.0.0/24"
      assert config["options"]["runtime"]["serversMemory"] == "6g"
      assert config["ports"] == local["ports"]
      assert config["image"] == local["image"]
      assert config["options"]["k3s"] == local["options"]["k3s"]
    end

    test "is created from its configuration, then its node is pinned to its CPUs", %{tmp_dir: dir} do
      test = self()

      expect(CommandRunnerMock, :run, 2, fn
        "k3d", ["cluster", "create", "--config", path] ->
          send(test, {:config, path |> File.read!() |> Jason.decode!()})
          {"", 0}

        "docker", ["update", "--cpuset-cpus", "0-1", "k3d-ehos-reference-server-0"] ->
          {"k3d-ehos-reference-server-0\n", 0}
      end)

      assert ReferenceUsage.create(
               CommandRunnerMock,
               %{"metadata" => %{"name" => "ehos-reference"}},
               2,
               dir
             ) == :ok

      assert_received {:config, %{"metadata" => %{"name" => "ehos-reference"}}}
    end

    test "is refused while one of its name exists, or while port 443 is taken" do
      pulls()
      stub(CommandRunnerMock, :run, fn "k3d", ["cluster", "get", "ehos-reference"] -> {"", 0} end)

      assert {:error, "The cluster ehos-reference exists" <> _} =
               ReferenceUsage.preflight(CommandRunnerMock, fn _port -> true end, EnvironmentMock)

      stub(CommandRunnerMock, :run, fn "k3d", ["cluster", "get", "ehos-reference"] ->
        {"no nodes found\n", 1}
      end)

      assert ReferenceUsage.preflight(CommandRunnerMock, fn _port -> true end, EnvironmentMock) ==
               :ok

      assert {:error, "Port 443 on 127.0.0.1 is in use" <> rest} =
               ReferenceUsage.preflight(CommandRunnerMock, &(&1 != 443), EnvironmentMock)

      assert rest =~ "k3d cluster stop ehos"
    end

    test "is refused before anything is made without the pull credential of ledger's images" do
      stub(EnvironmentMock, :get, fn
        "GHCR_USERNAME" -> "someone"
        "GHCR_TOKEN" -> ""
      end)

      assert {:error, "ehos-ledger's images are private on GHCR" <> _} =
               ReferenceUsage.preflight(CommandRunnerMock, fn _port -> true end, EnvironmentMock)
    end

    test "records its release's values without the cluster's CA certificate" do
      stub(CommandRunnerMock, :run, fn "helm", _args ->
        {~s({"environments":{"caCertificate":"-----BEGIN CERTIFICATE-----","imagePullSecret":"p"}}),
         0}
      end)

      assert ReferenceUsage.values(CommandRunnerMock) ==
               {:ok, %{"environments" => %{"imagePullSecret" => "p"}}}
    end

    test "says the values its release was installed with" do
      stub(CommandRunnerMock, :run, fn "helm",
                                       [
                                         "--kube-context",
                                         "k3d-ehos-reference",
                                         "get",
                                         "values",
                                         "ehos" | _
                                       ] ->
        {~s({"installation":{"name":"ehos-reference"}}), 0}
      end)

      assert ReferenceUsage.values(CommandRunnerMock) ==
               {:ok, %{"installation" => %{"name" => "ehos-reference"}}}
    end
  end

  describe "measuring" do
    test "is refused before anything is made while port 443 is taken" do
      stub(CommandRunnerMock, :run, fn "k3d", ["cluster", "get", "ehos-reference"] ->
        {"no nodes found\n", 1}
      end)

      pulls()

      assert {:error, "Port 443 on 127.0.0.1 is in use" <> _} =
               ReferenceUsage.measure(
                 runner: CommandRunnerMock,
                 environment: EnvironmentMock,
                 port_free?: &(&1 != 443)
               )
    end

    test "deletes the cluster when the scenario fails, unless it is kept" do
      test = self()

      stub(CommandRunnerMock, :run, fn
        "k3d", ["cluster", "get", "ehos-reference"] ->
          {"no nodes found\n", 1}

        "k3d", ["cluster", "delete", "ehos-reference"] ->
          send(test, :deleted)
          {"", 0}

        "k3d", ["cluster", "create" | _] ->
          {"no Docker\n", 1}
      end)

      pulls()

      opts = [
        runner: CommandRunnerMock,
        clock: ClockMock,
        environment: EnvironmentMock,
        port_free?: fn _port -> true end
      ]

      assert {:error, "`k3d` failed with exit status 1:\nno Docker\n"} =
               ReferenceUsage.measure(opts)

      assert_received :deleted

      assert {:error, _reason} = ReferenceUsage.measure([keep: true] ++ opts)
      refute_received :deleted
    end

    test "says when the cluster could not be deleted, with what k3d printed" do
      pulls()
      test = self()

      stub(CommandRunnerMock, :run, fn
        "k3d", ["cluster", "get", "ehos-reference"] -> {"no nodes found\n", 1}
        "k3d", ["cluster", "create" | _] -> {"no Docker\n", 1}
        "k3d", ["cluster", "delete", "ehos-reference"] -> {"the daemon went away\n", 1}
      end)

      assert {:error, _reason} =
               ReferenceUsage.measure(
                 runner: CommandRunnerMock,
                 clock: ClockMock,
                 environment: EnvironmentMock,
                 port_free?: fn _port -> true end,
                 progress: &send(test, &1)
               )

      assert_received {:warning, "The cluster ehos-reference is still there", reason}
      assert reason =~ "the daemon went away"
    end

    test "says what to install when a program is missing" do
      stub(CommandRunnerMock, :run, fn "helm", _args -> {:error, :not_found} end)

      assert {:error, "`helm` is not installed" <> _} = ReferenceUsage.values(CommandRunnerMock)
    end

    test "refuses values helm gives in another form" do
      stub(CommandRunnerMock, :run, fn "helm", _args -> {"[]", 0} end)

      assert {:error, "helm gave the release's values in a form this does not read"} =
               ReferenceUsage.values(CommandRunnerMock)
    end

    test "names the host, Docker, k3s and the versions it measured with" do
      stub(CommandRunnerMock, :run, fn
        "sysctl", ["-n", "machdep.cpu.brand_string"] -> {"Apple M3\n", 0}
        "lscpu", [] -> {"Architecture: aarch64\nModel name:   Neoverse-N1\n", 0}
        "docker", ["info" | _] -> {"12 8333336064\n", 0}
        "kubectl", ["--context", "k3d-ehos-reference" | _] -> {"v1.33.4+k3s1", 0}
        "git", ["rev-parse", "HEAD"] -> {"abc123\n", 0}
      end)

      facts = ReferenceUsage.facts(CommandRunnerMock, %{"ehos" => "sha256:1"})

      assert facts["host"]["cpu"] in ["Apple M3", "Neoverse-N1"]
      assert facts["host"]["docker"] == %{"cpus" => 12, "memory_mib" => 7948}
      assert is_binary(facts["host"]["architecture"])

      assert %{"ehos" => "sha256:1", "k3s" => "v1.33.4+k3s1", "commit" => "abc123"} =
               facts["versions"]

      assert is_binary(facts["versions"]["chart"])
      assert facts["versions"]["ehosctl"] == Ehosctl.version()
    end

    test "leaves out what Docker does not say" do
      stub(CommandRunnerMock, :run, fn
        "docker", _args -> {"Cannot connect to the Docker daemon", 1}
        _program, _args -> {"", 0}
      end)

      facts = ReferenceUsage.facts(CommandRunnerMock, %{})

      assert facts["host"]["docker"] == nil
      assert facts["versions"]["commit"] == nil
    end
  end

  test "the task refuses options it does not know, a rate below 1 or above 1000, and more people than it makes" do
    for args <- [
          ["--cpu", "2"],
          ["--cpus", "0"],
          ["--mcp-every", "0"],
          ["--dwell", "0"],
          ["--ledger-rps", "0"],
          ["--console-users", "4"],
          ["--ledger-rps", "1001"],
          ["--sql-per-second", "1001"]
        ] do
      assert_raise Mix.Error, ~r/Usage: mix ehos.reference_usage/, fn ->
        ReferenceUsageTask.run(args)
      end
    end
  end

  test "gives the mean seconds between samples, as their own times say" do
    samples =
      for seconds <- [0, 6, 12, 19],
          do: %{at: DateTime.add(~U[2026-12-15 10:00:00Z], seconds), phase: "steady"}

    assert Report.mean_interval_seconds(samples) == 6.3
    assert Report.mean_interval_seconds(Enum.take(samples, 1)) == nil
  end

  test "prints what each source sent and how many failed in each phase, and which pages failed" do
    table =
      Report.table(%{
        "pods" => [],
        "requests" => %{
          "ledger" => %{
            "phases" => %{
              "steady" => %{"sent" => 1500, "failed" => 3},
              "upgrade" => %{"sent" => 25, "failed" => 20}
            },
            "failed_pages" => []
          },
          "console" => %{
            "phases" => %{"steady" => %{"sent" => 90, "failed" => 2}},
            "failed_pages" => ["/applications", "/audit"]
          }
        }
      })

    assert table =~ ~r"^  ledger: steady 3/1500, upgrade 20/25$"m
    assert table =~ ~r"^  console: steady 2/90; failed pages: /applications /audit$"m
  end

  describe "the setup" do
    test "gives the people it printed" do
      logs =
        "Starting\n" <>
          ~s(REFERENCE_USAGE {"operator":{"email":"o@reference.test","password":"p1"},) <>
          ~s("console":[{"email":"c@reference.test","password":"p2"}]}\n)

      assert Scenario.people!(logs) == %{
               operator: %{email: "o@reference.test", password: "p1"},
               console: [%{email: "c@reference.test", password: "p2"}]
             }
    end

    test "refuses any other line without showing it, since it holds the passwords" do
      for line <- [
            ~s(REFERENCE_USAGE {"operator":{"email":"o@reference.test","password":"secret-1"}}),
            ~s(REFERENCE_USAGE {"people":[{"password":"secret-1"}]}),
            ~s(REFERENCE_USAGE {"operator":{"password":"secret-1"},"console":[]}),
            ~s(REFERENCE_USAGE {"operator":{"email":"o@reference.test","password":"p"},) <>
              ~s("console":[{"email":"c@reference.test"},{"password":"secret-1"}]}),
            ~s(REFERENCE_USAGE not json secret-1),
            "nothing"
          ] do
        error = assert_raise RuntimeError, fn -> Scenario.people!(line) end
        assert error.message == "the setup printed no people"
      end
    end

    test "is done when its Job succeeded, and says why when it failed" do
      assert Scenario.job_state(%{"status" => %{"succeeded" => 1}}) == :succeeded
      assert Scenario.job_state(%{"status" => %{"active" => 1}}) == :running
      assert Scenario.job_state(%{}) == :running

      assert Scenario.job_state(%{
               "status" => %{
                 "failed" => 1,
                 "conditions" => [
                   %{"reason" => "BackoffLimitExceeded", "message" => "Job has reached the limit"}
                 ]
               }
             }) == {:failed, "BackoffLimitExceeded: Job has reached the limit"}
    end
  end

  test "writes each run to the file, numbered, or starts it again", %{tmp_dir: dir} do
    path = Path.join(dir, "reference_usage.json")

    assert {:ok, %{"number" => 1}} = ReferenceUsage.write(path, %{"date" => "a"}, false)
    assert {:ok, %{"number" => 2}} = ReferenceUsage.write(path, %{"date" => "b"}, false)
    assert %{"runs" => [_, _]} = path |> File.read!() |> Jason.decode!()

    assert {:ok, %{"number" => 1}} = ReferenceUsage.write(path, %{"date" => "c"}, true)

    assert %{"schema" => "ehos.reference_usage/v1", "runs" => [%{"date" => "c"}]} =
             path |> File.read!() |> Jason.decode!()
  end

  test "samples the node every interval, each sample in the phase it was taken in" do
    stub(ClockMock, :sleep, fn _ms -> :ok end)
    stub(ClockMock, :utc_now, fn -> ~U[2026-12-15 10:00:00Z] end)

    stub(CommandRunnerMock, :run_bounded, fn
      "docker", ["exec", "node", "sh", "-c", _script], 15_000 ->
        {block("/sys/fs/cgroup", 30, 10, 5, 1, "0-1"), 0}

      "kubectl", ["--context", "k3d-ehos-reference" | _rest], 15_000 ->
        {~s({"items": []}), 0}
    end)

    sampler =
      Sampler.start("node", "k3d-ehos-reference", "warm",
        runner: CommandRunnerMock,
        clock: ClockMock,
        interval: 1
      )

    Sampler.phase(sampler, "steady")
    {samples, missed} = Sampler.stop(sampler)

    assert missed == 0
    assert [_ | _] = samples
    assert List.last(samples).phase == "steady"
    assert Enum.all?(samples, &(&1.readings.node.working_set == 25))
  end

  test "misses a sample whose program its runner killed for its time limit" do
    stub(ClockMock, :sleep, fn _ms -> :ok end)
    stub(ClockMock, :utc_now, fn -> ~U[2026-12-15 10:00:00Z] end)

    stub(CommandRunnerMock, :run_bounded, fn
      "docker", _args, 20 -> {block("/sys/fs/cgroup", 30, 10, 5, 1, "0-1"), 0}
      "kubectl", _args, 20 -> {:error, :timeout}
    end)

    sampler =
      Sampler.start("node", "k3d-ehos-reference", "warm",
        runner: CommandRunnerMock,
        clock: ClockMock,
        interval: 1,
        timeout: 20
      )

    assert {[], missed} = Sampler.stop(sampler)
    assert missed > 0
  end

  test "counts a sample it could not take as missed, and runs until it is stopped" do
    stub(ClockMock, :sleep, fn _ms -> :ok end)
    stub(ClockMock, :utc_now, fn -> ~U[2026-12-15 10:00:00Z] end)

    stub(CommandRunnerMock, :run_bounded, fn "docker", _args, _timeout ->
      {"No such container: node\n", 1}
    end)

    sampler =
      Sampler.start("node", "k3d-ehos-reference", "warm",
        runner: CommandRunnerMock,
        clock: ClockMock,
        interval: 1
      )

    assert Sampler.running?(sampler)
    assert {[], missed} = Sampler.stop(sampler)
    assert missed > 0
  end

  test "runs the setup in a Job of governance's pod template, without its probes or other containers" do
    template = %{
      "metadata" => %{"labels" => %{"app.kubernetes.io/name" => "ehos-governance"}},
      "spec" => %{
        "serviceAccountName" => "ehos-governance",
        "initContainers" => [%{"name" => "wait"}],
        "containers" => [
          %{
            "name" => "governance",
            "image" => "ehos@sha256:a",
            "args" => ["start"],
            "ports" => [%{"containerPort" => 4000}],
            "livenessProbe" => %{},
            "readinessProbe" => %{},
            "startupProbe" => %{},
            "resources" => %{"limits" => %{"memory" => "512Mi"}},
            "env" => [%{"name" => "X"}]
          },
          %{"name" => "sidecar"}
        ]
      }
    }

    assert Scenario.setup_job("ehos-reference-setup-1", template, "IO.puts(1)") == %{
             "apiVersion" => "batch/v1",
             "kind" => "Job",
             "metadata" => %{"name" => "ehos-reference-setup-1", "namespace" => "ehos-system"},
             "spec" => %{
               "backoffLimit" => 0,
               "ttlSecondsAfterFinished" => 600,
               "template" => %{
                 "metadata" => %{"labels" => %{"app.kubernetes.io/name" => "ehos-governance"}},
                 "spec" => %{
                   "serviceAccountName" => "ehos-governance",
                   "restartPolicy" => "Never",
                   "containers" => [
                     %{
                       "name" => "governance",
                       "image" => "ehos@sha256:a",
                       "env" => [%{"name" => "X"}],
                       "command" => ["/app/bin/ehos", "eval", "IO.puts(1)"],
                       "readinessProbe" => %{"tcpSocket" => %{"port" => 1}, "periodSeconds" => 60},
                       "resources" => %{
                         "requests" => %{"cpu" => "100m", "memory" => "512Mi"},
                         "limits" => %{"memory" => "1Gi"}
                       }
                     }
                   ]
                 }
               }
             }
           }
  end

  describe "a person's terminal" do
    test "runs ehosctl and gives its exit status and all it printed", %{tmp_dir: dir} do
      terminal = terminal(dir, ~s(printf 'out\\n'; printf 'err\\n' >&2; exit 3))

      assert Terminal.run(terminal, ["version"]) == {3, "out\nerr\n"}
    end

    test "stops an ehosctl that runs past its time limit, and says so", %{tmp_dir: dir} do
      pid_file = Path.join(dir, "pid")
      terminal = terminal(dir, ~s(echo $$ > "#{pid_file}"; exec sleep 30))

      # A busy machine may not start the program within a second, so more time is given only then:
      # what is not started leaves no process to look for.
      assert Enum.find([1, 5, 25], fn seconds ->
               assert_raise RuntimeError,
                            "ehosctl deploy ledger did not end within #{seconds} s",
                            fn ->
                              Terminal.run(
                                terminal,
                                ["deploy", "ledger", "--env", "x"],
                                seconds * 1_000
                              )
                            end

               match?({:ok, <<_, _::binary>>}, File.read(pid_file))
             end)

      pid = pid_file |> File.read!() |> String.trim()
      {state, _status} = System.cmd("ps", ["-p", pid, "-o", "stat="])
      assert String.trim(state) in ["", "Z"]
      refute_received {_port, {:data, _}}
    end

    test "says it stopped an ehosctl whose own program it stopped too", %{tmp_dir: dir} do
      terminal = terminal(dir, "sleep 30 & wait")

      assert_raise RuntimeError, "ehosctl env create did not end within 1 s", fn ->
        Terminal.run(terminal, ["env", "create", "x"], 1_000)
      end

      refute_received {_port, _message}
    end
  end

  test "finds what ehosctl printed, wherever its JSON holds it" do
    assert Scenario.find(%{"deployment" => %{"id" => "d-1", "state" => "active"}}, [
             "deployment",
             "id"
           ]) == "d-1"

    assert Scenario.find(%{"data" => [%{"promotion" => "p-2"}]}, ["promotion", "id"]) == "p-2"
    assert Scenario.find(%{"other" => 1}, ["token"]) == nil
  end

  test "takes the traffic's rates over its defaults, and nothing else" do
    rates = Traffic.traffic(ledger_rps: 9, keep: true)

    assert rates[:ledger_rps] == 9
    assert rates[:console_users] == 3
    assert rates[:steady] == 300
    refute Keyword.has_key?(rates, :keep)
  end

  test "opens every page of the console a person reaches, except those of a record made in the run" do
    router = File.read!(Ehos.Dev.path("lib/ehos_web/router.ex"))

    # The authenticated live sessions: from the account's to the end of the console's.
    [_before, sessions] = String.split(router, "live_session :account,", parts: 2)
    [sessions, _after] = String.split(sessions, "live_session :current_person,", parts: 2)
    routes = for [_, path] <- Regex.scan(~r/^\s+live "([^"]+)"/m, sessions), do: path

    # A token, or the id of a record the run makes, names no page known before the run.
    unknown = [
      "/account/profile/confirm-email/:token",
      "/account/second-factor/:token",
      "/applications/:name/promotions/:id",
      "/applications/:name/deployments/:id/graph",
      "/domains/:name",
      "/bindings/:principal"
    ]

    # An address that only sends the browser on to a page the list opens.
    sent_on = ["/installation/templates/:name/edit", "/environments/:name/landscape"]
    paths = Enum.map(Console.pages(), &(&1 |> URI.parse() |> Map.fetch!(:path)))

    for route <- routes -- (unknown ++ sent_on) do
      pattern =
        route
        |> String.split("/")
        |> Enum.map_join(
          "/",
          &if(String.starts_with?(&1, ":"), do: "[^/]+", else: Regex.escape(&1))
        )

      assert Enum.any?(paths, &Regex.match?(~r/\A#{pattern}\z/, &1)),
             "no page opens #{route}"
    end

    assert length(routes) > 30
  end

  defp terminal(dir, body) do
    binary = Path.join(dir, "ehosctl")
    File.write!(binary, "#!/bin/sh\n" <> body <> "\n")
    File.chmod!(binary, 0o700)
    Terminal.new(Path.join(dir, "terminals"), "person", binary, Path.join(dir, "ca.crt"))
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
      readings: %{
        node: node,
        k3s: nil,
        pods: Map.new(pods, fn {uid, {_pod, r}} -> {uid, r} end),
        sampler_cpu_usec: 70_000
      },
      pods: Map.new(pods, fn {uid, {pod, _r}} -> {uid, pod} end)
    }
  end
end

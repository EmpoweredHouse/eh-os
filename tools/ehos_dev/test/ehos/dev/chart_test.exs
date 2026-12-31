defmodule Ehos.Dev.ChartTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.Chart
  alias Ehos.Dev.Chart.Usage
  alias Ehos.Dev.CommandRunnerMock

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @plugins "NAME    \tVERSION\tTYPE  \nunittest\t1.1.2  \tcli/v1\n"
  @readme "# The EHOS chart\n"
  @unittest_install [
    "plugin",
    "install",
    "https://github.com/helm-unittest/helm-unittest",
    "--version",
    "v1.1.2",
    "--verify=false"
  ]

  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("0", 64)

  # A chart directory holding only what the checks read, its README, and a reference usage file.
  setup %{tmp_dir: tmp_dir} do
    chart = Path.join(tmp_dir, "ehos")
    File.mkdir_p!(chart)
    File.write!(Path.join(chart, "README.md"), @readme)
    reference = Path.join(tmp_dir, "reference_usage.json")
    File.write!(reference, Jason.encode!(reference()))
    %{chart: chart, reference: reference}
  end

  describe "check/1 on a correct chart" do
    test "passes lint, the chart's tests, validation and the docs check, in that order", %{
      chart: chart
    } do
      mock_tools()

      checks = check(chart)

      assert Enum.map(checks, &elem(&1, 1)) == ~w(lint unittest kubeconform docs usage)
      assert failures(checks) == []
    end

    test "lints strictly, in ehos-system, with every required value set", %{chart: chart} do
      mock_tools(%{["lint" | :_] => &send_args/1})

      check(chart)

      assert_received {:args, ["lint", ^chart, "--strict", "--namespace", "ehos-system" | set]}
      assert "image.digest=sha256:" <> digest = Enum.at(set, 1)
      assert String.length(digest) == 64
      assert "governance.host=ehos.example.com" in set
    end

    test "validates against Kubernetes 1.37.1 and the pinned CRDs catalog, skipping only CRD objects",
         %{chart: chart} do
      test_pid = self()

      mock_tools(%{
        kubeconform: fn args ->
          send(test_pid, {:kubeconform, args})
          {"Summary: 11 valid\n", 0}
        end
      })

      check(chart)

      assert_received {:kubeconform, args}
      assert ["-strict", "-summary", "-kubernetes-version", "1.37.1" | rest] = args
      assert ["-schema-location", "default", "-schema-location", catalog | rest] = rest
      assert catalog =~ ~r"^https://raw.githubusercontent.com/datreeio/CRDs-catalog/[0-9a-f]{40}/"
      assert ["-skip", "CustomResourceDefinition", "-cache", cache, _rendered_dir] = rest
      assert File.dir?(cache)
    end
  end

  describe "check/1 reports" do
    test "a failing lint with helm's own output", %{chart: chart} do
      mock_tools(%{["lint" | :_] => fn _args -> {"[ERROR] templates/: bad\n", 1} end})

      assert failures(check(chart)) == [{"lint", "`helm` failed:\n[ERROR] templates/: bad\n"}]
    end

    test "a missing helm-unittest plugin, and how to install it", %{chart: chart} do
      mock_tools(%{["plugin", "list"] => fn _args -> {"NAME\tVERSION\n", 0} end})

      assert failures(check(chart)) == [
               {"unittest", "helm-unittest 1.1.2 is not installed. Run `mix ehos.chart.setup`"}
             ]
    end

    test "another version of helm-unittest as not installed", %{chart: chart} do
      mock_tools(%{["plugin", "list"] => fn _args -> {"unittest\t1.0.3\tcli/v1\n", 0} end})

      assert failures(check(chart)) == [
               {"unittest", "helm-unittest 1.1.2 is not installed. Run `mix ehos.chart.setup`"}
             ]
    end

    test "an object kubeconform rejects", %{chart: chart} do
      mock_tools(%{kubeconform: fn _args -> {"Deployment is invalid: bogusField\n", 1} end})

      assert failures(check(chart)) == [
               {"kubeconform", "`kubeconform` failed:\nDeployment is invalid: bogusField\n"}
             ]
    end

    test "a chart that does not render, without running kubeconform", %{chart: chart} do
      mock_tools(%{
        ["template" | :_] => fn _args -> {"Error: image.digest is required\n", 1} end,
        kubeconform: fn _args -> flunk("kubeconform ran on a chart that did not render") end
      })

      assert failures(check(chart)) == [
               {"kubeconform", "`helm` failed:\nError: image.digest is required\n"},
               {"usage", "`helm` failed:\nError: image.digest is required\n"}
             ]
    end

    test "a missing kubeconform, and how to install it", %{chart: chart} do
      mock_tools(%{kubeconform: fn _args -> {:error, :not_found} end})

      assert failures(check(chart)) == [
               {"kubeconform",
                "`kubeconform` is not installed. Run `asdf install` in this directory"}
             ]
    end

    test "a README that differs from what helm-docs generates", %{chart: chart} do
      mock_tools(%{docs: "# The EHOS chart\n\n| a new value |\n"})

      assert failures(check(chart)) == [
               {"docs",
                "#{chart}/README.md is out of date. " <>
                  "Run `helm-docs --chart-search-root #{chart}` and commit it"}
             ]
    end

    test "that the committed README is left alone", %{chart: chart} do
      mock_tools(%{docs: "# Something else\n"})

      check(chart)

      assert File.read!(Path.join(chart, "README.md")) == @readme
    end
  end

  describe "check/1's usage check" do
    test "passes pods that request their measured peak, and says what the requests take", %{
      chart: chart
    } do
      mock_rendered(rendered())

      assert {:ok, "usage", message} = usage(check(chart))

      assert message ==
               "every pod requests what it was measured to use; the requests take " <>
                 "672 of 3828 MiB and 251m of 2000m; a rollout of EHOS takes 150m and 176 MiB " <>
                 "more while it runs"
    end

    # D-271 (#3081): a Deployment of one replica keeps its extra pod, and one of two or more rolls
    # with none; what the extra pods request is the room a rollout takes beside EHOS at rest.
    test "counts the room a rollout takes: one extra pod for one replica, none for two", %{
      chart: chart
    } do
      mock_rendered(
        rendered(%{}, %{
          "ehos-gateway" => {2, %{"maxSurge" => 0, "maxUnavailable" => 1}},
          "ehos-operator" => {1, %{"maxSurge" => 1, "maxUnavailable" => 0}}
        })
      )

      assert usage(check(chart)) ==
               {:ok, "usage",
                "every pod requests what it was measured to use; the requests take " <>
                  "752 of 3828 MiB and 351m of 2000m; a rollout of EHOS takes 50m and 96 MiB " <>
                  "more while it runs"}
    end

    test "counts no room for a Deployment that is recreated", %{chart: chart} do
      mock_rendered(rendered(%{}, %{"ehos-gateway" => {1, :recreate}}))

      assert usage(check(chart)) ==
               {:ok, "usage",
                "every pod requests what it was measured to use; the requests take " <>
                  "672 of 3828 MiB and 251m of 2000m; a rollout of EHOS takes 50m and 96 MiB " <>
                  "more while it runs"}
    end

    test "refuses an extra pod in the rollout of two or more replicas, Kubernetes' default too",
         %{
           chart: chart
         } do
      mock_rendered(
        rendered(%{}, %{
          "ehos-gateway" => {2, %{"maxSurge" => 1, "maxUnavailable" => 1}},
          "ehos-operator" => {3, nil}
        })
      )

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator runs 3 replicas and adds 1 pod in a rollout: give it " <>
                  "maxSurge 0 and maxUnavailable 1, so that an upgrade takes no room for it (D-271)\n" <>
                  "ehos-system/ehos-gateway runs 2 replicas and adds 1 pod in a rollout: give it " <>
                  "maxSurge 0 and maxUnavailable 1, so that an upgrade takes no room for it (D-271)"}
    end

    # Kubernetes stops one pod when both values come to none.
    test "refuses a rollout that stops the only replica because it may add none", %{
      chart: chart
    } do
      mock_rendered(
        rendered(%{}, %{"ehos-operator" => {1, %{"maxSurge" => 0, "maxUnavailable" => "25%"}}})
      )

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator runs 1 replica and stops it in a rollout: give it " <>
                  "maxSurge 1 and maxUnavailable 0, so that it serves while its new pod starts (D-271)"}
    end

    test "refuses a rollout that stops the only replica, in numbers or in a percentage", %{
      chart: chart
    } do
      mock_rendered(
        rendered(%{}, %{
          "ehos-gateway" => {1, %{"maxSurge" => 0, "maxUnavailable" => 1}},
          "ehos-operator" => {1, %{"maxSurge" => "25%", "maxUnavailable" => "100%"}}
        })
      )

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator runs 1 replica and stops it in a rollout: give it " <>
                  "maxSurge 1 and maxUnavailable 0, so that it serves while its new pod starts (D-271)\n" <>
                  "ehos-system/ehos-gateway runs 1 replica and stops it in a rollout: give it " <>
                  "maxSurge 1 and maxUnavailable 0, so that it serves while its new pod starts (D-271)"}
    end

    test "renders every feature the reference installation runs", %{chart: chart} do
      test_pid = self()

      mock_tools(%{
        ["template", "ehos", chart | :_] => fn args ->
          if "--output-dir" not in args, do: send(test_pid, {:template, args})
          {rendered(), 0}
        end
      })

      check(chart)

      assert_received {:template, args}
      assert "governance.ingress.tls.secretName=ehos-governance-tls" in args
      assert "environments.ingress.tls=true" in args
    end

    test "refuses a memory request 64Mi above the peak", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-operator" => resources("50m", "160Mi", "512Mi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator requests 160Mi of memory, more than one 16Mi step above its " <>
                  "peak of 86 MiB: request at most 102Mi (D-241)"}
    end

    test "refuses a memory request below the peak", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-operator" => resources("50m", "80Mi", "224Mi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator requests 80Mi of memory, below its peak of 86 MiB (D-241)"}
    end

    test "refuses a memory request below what the run that checks the values used", %{
      chart: chart
    } do
      mock_rendered(rendered(%{"ehos-nats" => resources("1m", "8Mi", "136Mi", "nats")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-nats requests 16Mi of memory, below the 17 MiB it used in the " <>
                  "run that checks the values: raise it one 16Mi step, with why (D-241)"}
    end

    test "takes one 16Mi step above the rounded peak where the run that checks the values used more",
         %{chart: chart} do
      collector = &deployment("ehos-collector", resources("50m", &1, "512Mi"))

      mock_rendered(rendered() <> "\n---\n" <> collector.("128Mi"))
      assert {:ok, "usage", _message} = usage(check(chart))

      mock_rendered(rendered() <> "\n---\n" <> collector.("144Mi"))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-collector requests 144Mi of memory, more than one 16Mi step above its " <>
                  "peak of 109 MiB: request at most 128Mi (D-241)"}
    end

    test "refuses a memory limit below twice the request or 128Mi above it", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-operator" => resources("50m", "96Mi", "192Mi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator: its container main has a memory limit of 192Mi, " <>
                  "below twice its request and 128Mi above it, 224Mi (D-241)"}
    end

    test "refuses a pod said not to be measured once the file holds it", %{chart: chart} do
      mock_rendered(rendered())
      ledger = %{grants_job() | name: "ehos-env-production/ledger", sized: {:unmeasured, "none"}}

      assert usage(check(chart, operator: {:ok, [ledger]})) ==
               {:error, "usage",
                "ehos-env-production/ledger is measured now: take it out of the pods " <>
                  "Ehos.Dev.Chart.Usage says are not measured, so that its request is held to its peak"}
    end

    test "finds a pod the operator makes by the names it has in each environment", %{
      chart: chart
    } do
      mock_rendered(rendered())

      proxy = %{
        grants_job()
        | name: "a bus proxy",
          sized: {:unmeasured, "no application uses events"}
      }

      assert {:ok, "usage", _message} = usage(check(chart, operator: {:ok, [proxy]}))

      measured = Map.put(proxy, :matches, ~r{^ehos-env-production/led})

      assert usage(check(chart, operator: {:ok, [measured]})) ==
               {:error, "usage",
                "a bus proxy is measured now: take it out of the pods " <>
                  "Ehos.Dev.Chart.Usage says are not measured, so that its request is held to its peak"}
    end

    test "refuses a pod with no entry in the file", %{chart: chart} do
      mock_rendered(
        rendered() <> "\n---\n" <> deployment("ehos-new", resources("50m", "96Mi", "224Mi"))
      )

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-new has no entry in tools/ehos_dev/priv/reference_usage.json. " <>
                  "Measure it with `mix ehos.reference_usage`, or say in Ehos.Dev.Chart.Usage why " <>
                  "it is sized otherwise"}
    end

    test "holds a memory limit of zero to the rule", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-operator" => resources("50m", "96Mi", "0Mi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator: its container main has a memory limit of 0Mi, below " <>
                  "twice its request and 128Mi above it, 224Mi (D-241)"}
    end

    test "refuses a CPU limit, and a container with no memory limit", %{chart: chart} do
      operator = %{
        "requests" => %{"cpu" => "50m", "memory" => "96Mi"},
        "limits" => %{"cpu" => "500m"}
      }

      mock_rendered(rendered(%{"ehos-operator" => operator}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator: its container main has no memory limit (D-241)\n" <>
                  "ehos-system/ehos-operator: its container main has a CPU limit, which EHOS " <>
                  "sets none of (D-241)"}
    end

    test "refuses a CPU request below the pod's mean", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-nats" => resources("0m", "24Mi", "152Mi", "nats")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-nats requests 0m of CPU, below its mean of 1m (D-241)"}
    end

    test "refuses less CPU than a pod of EHOS's release needs to start, and the gateway more", %{
      chart: chart
    } do
      mock_rendered(
        rendered(%{
          "ehos-operator" => resources("10m", "96Mi", "224Mi"),
          "ehos-gateway" => resources("50m", "80Mi", "208Mi")
        })
      )

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-system/ehos-operator requests 10m of CPU, below the 50m a pod of EHOS's " <>
                  "release needs to start during an upgrade (D-241)\n" <>
                  "ehos-system/ehos-gateway requests 50m of CPU, below the 100m a pod of EHOS's " <>
                  "release needs to start during an upgrade (D-241)"}
    end

    test "holds a pod sized from its configuration to its peak, with no upper bound", %{
      chart: chart
    } do
      mock_rendered(rendered(%{"shared" => resources("14m", "512Mi", "1Gi")}))
      assert {:ok, "usage", _message} = usage(check(chart))

      mock_rendered(rendered(%{"shared" => resources("14m", "96Mi", "1Gi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "ehos-data/shared requests 96Mi of memory, below its peak of 112 MiB (D-241)"}
    end

    test "takes a pod the measurement does not hold at what it says, its limits still held", %{
      chart: chart,
      reference: reference
    } do
      unmeasured = %{
        name: "a bus proxy",
        replicas: 1,
        containers: [%{"name" => "main", "resources" => resources("50m", "256Mi", "1Gi")}],
        init: [],
        beam: true,
        sized: {:unmeasured, "no application uses events"}
      }

      mock_rendered(rendered())
      assert {:ok, "usage", _message} = usage(check(chart, operator: {:ok, [unmeasured]}))

      with_cpu =
        put_in(unmeasured, [:containers, Access.at(0), "resources", "limits", "cpu"], "1")

      mock_rendered(rendered())

      assert usage(check(chart, reference: reference, operator: {:ok, [with_cpu]})) ==
               {:error, "usage",
                "a bus proxy: its container main has a CPU limit, which EHOS sets none of (D-241)"}

      low_limit =
        put_in(unmeasured, [:containers, Access.at(0), "resources", "limits", "memory"], "300Mi")

      mock_rendered(rendered())

      assert usage(check(chart, reference: reference, operator: {:ok, [low_limit]})) ==
               {:error, "usage",
                "a bus proxy: its container main has a memory limit of 300Mi, below twice its " <>
                  "request and 128Mi above it, 512Mi (D-241)"}
    end

    test "counts the pods beside the chart, at their requests or by the rule, against the minimum",
         %{chart: chart} do
      mock_rendered(rendered())

      others = %{
        "ehos-env-production/ledger" => %{"requests" => %{"memory" => "3500Mi"}}
      }

      assert usage(check(chart, others: others)) ==
               {:error, "usage",
                "the requests take 4140 MiB of memory, more than the 3828 MiB that the minimum " <>
                  "server's 4952 MiB leaves after k3s's reserve and the kubelet's eviction " <>
                  "threshold (D-241)"}
    end

    test "counts a pod beside the chart at its request though the runs did not see it",
         %{chart: chart} do
      mock_rendered(rendered())

      others = %{"kube-system/coredns" => %{"requests" => %{"memory" => "3400Mi"}}}

      assert usage(check(chart, others: others)) ==
               {:error, "usage",
                "the requests take 4072 MiB of memory, more than the 3828 MiB that the minimum " <>
                  "server's 4952 MiB leaves after k3s's reserve and the kubelet's eviction " <>
                  "threshold (D-241)"}
    end

    test "refuses requests above the minimum server's CPU", %{chart: chart} do
      mock_rendered(rendered(%{"ehos-operator" => resources("1900m", "96Mi", "224Mi")}))

      assert usage(check(chart)) ==
               {:error, "usage",
                "the requests take 2101m of CPU, more than the minimum server's 2000m (D-241)"}
    end

    test "says why when the operator's pods cannot be read", %{chart: chart, reference: reference} do
      mock_rendered(rendered())

      checks =
        Chart.check(
          runner: CommandRunnerMock,
          chart: chart,
          schema_cache: Path.join(Path.dirname(chart), "schemas"),
          reference: reference,
          others: %{}
        )

      assert {:error, "usage", "eh-os's Ehos.Cluster.Room.grants_job/0, " <> rest} = usage(checks)
      assert rest =~ "run `mix ehos.chart.check` from eh-os's root"
    end

    test "says when the file cannot be read", %{chart: chart} do
      mock_rendered(rendered())
      missing = Path.join(Path.dirname(chart), "missing.json")

      assert usage(check(chart, reference: missing)) ==
               {:error, "usage", "#{missing} cannot be read as the reference usage file"}
    end
  end

  describe "Usage.others/0" do
    test "names the requests of each pod beside the chart that the sum counts" do
      others = Usage.others()

      assert Map.new(others, fn {pod, %{"requests" => requests}} ->
               {pod, requests |> Map.take(["cpu", "memory"]) |> Map.keys()}
             end) == %{
               "cert-manager/cert-manager" => ["cpu", "memory"],
               "cert-manager/cert-manager-cainjector" => ["cpu", "memory"],
               "cert-manager/cert-manager-webhook" => ["cpu", "memory"],
               "cert-manager/trust-manager" => ["cpu", "memory"],
               "cnpg-system/cnpg-cloudnative-pg" => ["cpu", "memory"],
               "ehos-ingress/traefik" => ["cpu", "memory"],
               "kube-system/coredns" => ["cpu", "memory"],
               "kube-system/metrics-server" => ["cpu", "memory"]
             }
    end
  end

  describe "Usage.derive/1" do
    test "agrees with the derived values the committed file holds" do
      file = "priv/reference_usage.json" |> File.read!() |> Jason.decode!()

      assert {:ok, measured} = Usage.derive(file)

      committed =
        Map.new(file["derived"]["pods"], fn pod ->
          {pod["pod"],
           %{
             peak_mib: pod["peak_working_set_mib"],
             mean_millicores: pod["mean_cpu_millicores"],
             replicas: pod["replicas"],
             one_sample: pod["one_sample"]
           }}
        end)

      assert Map.new(measured, fn {pod, values} ->
               {pod, Map.take(values, [:peak_mib, :mean_millicores, :replicas, :one_sample])}
             end) == committed
    end

    test "refuses a file that names no runs to derive from" do
      assert Usage.derive(%{"runs" => []}) ==
               {:error, "the reference usage file names no runs to derive the values from"}

      assert Usage.derive(%{"runs" => [], "derived_from_runs" => [1, 2]}) ==
               {:error, "the reference usage file holds no run [1, 2]"}
    end

    test "refuses a file whose check run is missing, or whose runs were refused" do
      run = fn number, refused -> %{"number" => number, "refused" => refused, "pods" => []} end

      assert Usage.derive(%{
               "runs" => [run.(1, []), run.(2, [])],
               "derived_from_runs" => [1, 2],
               "check_run" => 3
             }) == {:error, "the reference usage file holds no run [3]"}

      assert Usage.derive(%{
               "runs" => [run.(1, []), run.(2, ["the node had 1 CPU"]), run.(3, [])],
               "derived_from_runs" => [1, 2],
               "check_run" => 3
             }) ==
               {:error,
                "run 2 of the reference usage file was refused by `mix ehos.reference_usage`: " <>
                  "the node had 1 CPU"}
    end
  end

  describe "setup/1" do
    test "does nothing when the pinned plugin is installed" do
      mock_plugin_list(@plugins)

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "helm-unittest 1.1.2 is installed"}
    end

    test "installs the pinned version, unverified because it is not signed" do
      mock_plugin_list("NAME\tVERSION\n")
      mock_plugin_install({"Installed plugin: unittest\n", 0})

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "installed helm-unittest 1.1.2"}
    end

    test "replaces another version" do
      mock_plugin_list("unittest\t1.0.3\n")
      mock_plugin_uninstall({"", 0})
      mock_plugin_install({"", 0})

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "installed helm-unittest 1.1.2"}
    end

    test "reports a failed uninstall of another version instead of installing over it" do
      mock_plugin_list("unittest\t1.0.3\n")
      mock_plugin_uninstall({"permission denied\n", 1})

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "uninstalling helm-unittest 1.0.3 failed:\npermission denied\n"}
    end

    test "reports a failed installation with helm's output" do
      mock_plugin_list("")
      mock_plugin_install({"no route to host\n", 1})

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "installing helm-unittest failed:\nno route to host\n"}
    end

    test "says how to install helm when it is missing" do
      mock_helm_missing()

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "`helm` is not installed. Run `asdf install` in this directory"}
    end
  end

  # Stubs every tool the checks run with a passing result. `overrides` replaces one: a helm
  # subcommand by its leading arguments (`["lint" | :_]` matches any `helm lint …`), `:kubeconform`,
  # or `:docs` with the README helm-docs writes (by default the committed one).
  defp mock_tools(overrides \\ %{}) do
    stub(CommandRunnerMock, :run, fn
      "helm", args ->
        overrides
        |> Enum.find_value(&helm_override(&1, args))
        |> Kernel.||(&helm/1)
        |> then(& &1.(args))

      "kubeconform", args ->
        Map.get(overrides, :kubeconform, fn _args -> {"Summary: valid\n", 0} end).(args)

      "helm-docs", ["--chart-search-root", copy] ->
        File.write!(Path.join(copy, "README.md"), Map.get(overrides, :docs, @readme))
        {"", 0}
    end)
  end

  defp helm_override({key, fun}, args) when is_list(key), do: if(prefix?(key, args), do: fun)
  defp helm_override(_override, _args), do: nil

  defp helm(["plugin", "list"]), do: {@plugins, 0}
  defp helm(_args), do: {"", 0}

  defp prefix?(:_, _args), do: true
  defp prefix?([], []), do: true
  defp prefix?([same | key], [same | args]), do: prefix?(key, args)
  defp prefix?(_key, _args), do: false

  defp send_args(args) do
    send(self(), {:args, args})
    {"", 0}
  end

  # Checks `chart` with the mocked tools, keeping kubeconform's cache beside it, against the
  # reference file beside it, with the operator's grants Job alone and no pod beside the chart's.
  defp check(chart, opts \\ []) do
    Chart.check(
      [
        runner: CommandRunnerMock,
        chart: chart,
        schema_cache: Path.join(Path.dirname(chart), "schemas"),
        reference: Path.join(Path.dirname(chart), "reference_usage.json"),
        operator: {:ok, [grants_job()]},
        others: %{}
      ]
      |> Keyword.merge(opts)
    )
  end

  defp grants_job do
    %{
      name: "a grants Job",
      replicas: 1,
      containers: [%{"name" => "main", "resources" => resources("50m", "128Mi", "256Mi")}],
      init: [],
      beam: true,
      sized: {:source, "Ehos.Cluster.Room"}
    }
  end

  # A reference usage file: runs 1 and 2 derive the values, run 3 checks them. Each pod's peak in
  # MiB and mean CPU in millicores; ledger is the application's, and a grants Job was seen once.
  defp reference do
    pod = fn {namespace, workload, peak, mean} ->
      %{
        "namespace" => namespace,
        "workload" => workload,
        "replicas" => 1,
        "peak_working_set_mib" => peak,
        "mean_cpu_millicores" => mean
      }
    end

    pods = [
      {"ehos-system", "ehos-operator", 86, 5},
      {"ehos-system", "ehos-gateway", 76, 1},
      {"ehos-system", "ehos-nats", 16, 1},
      {"ehos-system", "ehos-collector", 109, 23},
      {"ehos-data", "shared", 112, 14},
      {"ehos-env-production", "ledger", 30, 13},
      {"ehos-env-production", "ehos-grants-ledger-4330daefca", 1, nil}
    ]

    run = fn number, pods -> %{"number" => number, "pods" => Enum.map(pods, pod)} end

    check =
      pods
      |> List.replace_at(2, {"ehos-system", "ehos-nats", 17, 1})
      |> List.replace_at(3, {"ehos-system", "ehos-collector", 113, 23})

    %{
      "derived_from_runs" => [1, 2],
      "check_run" => 3,
      "runs" => [run.(1, pods), run.(2, pods), run.(3, check)]
    }
  end

  # The rendered chart, each pod requesting its peak rounded up to 16Mi; `overrides` replaces a
  # pod's resources by its name, and `rollouts` a Deployment's replicas and its rolling update, nil
  # for none named, or `:recreate`.
  defp rendered(overrides \\ %{}, rollouts \\ %{}) do
    resources = fn name, default -> Map.get(overrides, name, default) end
    rollout = fn name -> Map.get(rollouts, name, {1, nil}) end

    Enum.join(
      [
        deployment(
          "ehos-operator",
          resources.("ehos-operator", resources("50m", "96Mi", "224Mi")),
          rollout.("ehos-operator")
        ),
        deployment(
          "ehos-gateway",
          resources.("ehos-gateway", resources("100m", "80Mi", "208Mi")),
          rollout.("ehos-gateway")
        ),
        nats(resources.("ehos-nats", resources("1m", "24Mi", "152Mi", "nats"))),
        Jason.encode!(%{
          "apiVersion" => "postgresql.cnpg.io/v1",
          "kind" => "Cluster",
          "metadata" => %{"name" => "shared", "namespace" => "ehos-data"},
          "spec" => %{
            "instances" => 1,
            "resources" => resources.("shared", resources("14m", "192Mi", "384Mi"))
          }
        }),
        Jason.encode!(%{
          "apiVersion" => "v1",
          "kind" => "Service",
          "metadata" => %{"name" => "x"}
        })
      ],
      "\n---\n"
    )
  end

  defp deployment(name, resources, {replicas, rolling} \\ {1, nil}) do
    strategy =
      case rolling do
        nil -> %{}
        :recreate -> %{"strategy" => %{"type" => "Recreate"}}
        update -> %{"strategy" => %{"type" => "RollingUpdate", "rollingUpdate" => update}}
      end

    Jason.encode!(%{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => %{"name" => name, "namespace" => "ehos-system"},
      "spec" =>
        Map.merge(strategy, %{
          "replicas" => replicas,
          "template" => %{
            "spec" => %{
              "containers" => [%{"name" => "main", "image" => @image, "resources" => resources}]
            }
          }
        })
    })
  end

  # NATS: its server and its reloader, which is not EHOS's release.
  defp nats(resources) do
    Jason.encode!(%{
      "apiVersion" => "apps/v1",
      "kind" => "StatefulSet",
      "metadata" => %{"name" => "ehos-nats", "namespace" => "ehos-system"},
      "spec" => %{
        "replicas" => 1,
        "template" => %{
          "spec" => %{
            "containers" => [
              %{"name" => "nats", "image" => "nats", "resources" => resources},
              %{
                "name" => "reloader",
                "image" => "reloader",
                "resources" => resources("0m", "8Mi", "144Mi", "reloader")
              }
            ]
          }
        }
      }
    })
  end

  defp resources(cpu, memory, limit, _container \\ nil),
    do: %{"requests" => %{"cpu" => cpu, "memory" => memory}, "limits" => %{"memory" => limit}}

  defp usage(checks), do: List.keyfind(checks, "usage", 1)

  defp mock_rendered(output),
    do: mock_tools(%{["template", "ehos" | :_] => fn _args -> {output, 0} end})

  defp failures(checks), do: for({:error, name, message} <- checks, do: {name, message})

  defp mock_plugin_list(output),
    do: expect(CommandRunnerMock, :run, fn "helm", ["plugin", "list"] -> {output, 0} end)

  # The pinned version, unverified because it is not signed.
  defp mock_plugin_install(answer),
    do: expect(CommandRunnerMock, :run, fn "helm", @unittest_install -> answer end)

  defp mock_plugin_uninstall(answer),
    do:
      expect(CommandRunnerMock, :run, fn "helm", ["plugin", "uninstall", "unittest"] ->
        answer
      end)

  defp mock_helm_missing,
    do: expect(CommandRunnerMock, :run, fn "helm", _args -> {:error, :not_found} end)
end

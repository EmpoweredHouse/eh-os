defmodule Ehos.Dev.ReferenceUsage do
  @moduledoc """
  Measures what a reference installation of EHOS uses, so the chart's requests and limits and the
  smallest server come from a measurement.

  `measure/1` makes a k3d cluster of its own, `ehos-reference`, beside none other on port 443: one
  node, pinned to a number of CPUs with a cpuset, so that a pod without a CPU limit sees that many,
  and capped in memory. It installs ehos_platform's prerequisites at the version the pinned
  `ehosctl` installs, and EHOS from this checkout's chart with the chart's defaults and only what an
  install needs: the host, the TLS secret, the pull credential. Then it runs the scenario
  (`Ehos.Dev.ReferenceUsage.Scenario`) while `Ehos.Dev.ReferenceUsage.Sampler` reads every pod's
  cgroup, summarizes it (`Ehos.Dev.ReferenceUsage.Report`), and deletes the cluster.

  `write/3` adds the run to `priv/reference_usage.json`, beside the values, the versions, and the
  host's CPU and architecture.
  """

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EnvironmentImpl
  alias Ehos.Dev.ReferenceUsage.Report
  alias Ehos.Dev.ReferenceUsage.Scenario
  alias EhosPlatform.ClockImpl
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.Install
  alias EhosPlatform.K3d.Cluster, as: K3dCluster
  alias EhosPlatform.K3d.Ports

  @name "ehos-reference"
  @registry "k3d-ehos-reference-registry.localhost"
  @registry_port 5112
  # Not the subnet of the developer's cluster, 10.248.0.0/24, nor of `ehosctl local`'s,
  # 10.249.0.0/24 (EhosPlatform.K3d.Cluster): Docker makes no network over another's subnet.
  @subnet "10.250.0.0/24"
  @file_path "tools/ehos_dev/priv/reference_usage.json"
  @namespace "ehos-system"

  @typedoc "What one run found, as the file holds it."
  @type run :: map()

  @doc "The name of the cluster the measurement makes and deletes."
  @spec name() :: String.t()
  def name, do: @name

  @doc "The kubeconfig context of the measurement's cluster."
  @spec context() :: String.t()
  def context, do: "k3d-" <> @name

  @doc "The Docker container of the measurement's one node, whose cgroup is the node's."
  @spec node_container() :: String.t()
  def node_container, do: "k3d-#{@name}-server-0"

  @doc "Where `write/3` keeps the runs."
  @spec file() :: Path.t()
  def file, do: Ehos.Dev.path(@file_path)

  @doc """
  The k3d configuration of the measurement's cluster: the local cluster's, as
  `EhosPlatform.K3d.Cluster.config/1` gives it for `Ehos.Dev.Cluster.cluster/0`, with a name, a
  registry and a subnet of its own, and its node's memory capped at
  `memory`, such as `6g`. k3d then shows the kubelet that much memory too. It publishes 443 as the
  local cluster does, so the console's address is one URL in the cluster and on this machine (D-45).
  """
  @spec k3d_config(map(), String.t()) :: map()
  def k3d_config(local, memory) do
    local
    |> put_in(["metadata", "name"], @name)
    |> Map.put("subnet", @subnet)
    |> put_in(["registries", "create"], %{
      "name" => @registry,
      "host" => "127.0.0.1",
      "hostPort" => Integer.to_string(@registry_port)
    })
    |> update_in(["options"], fn options ->
      Map.update(options || %{}, "runtime", %{"serversMemory" => memory}, fn runtime ->
        Map.put(runtime || %{}, "serversMemory", memory)
      end)
    end)
  end

  @doc """
  The cpuset of the first `cpus` CPUs, as `docker update --cpuset-cpus` takes it.

      iex> Ehos.Dev.ReferenceUsage.cpuset(2)
      "0-1"
  """
  @spec cpuset(pos_integer()) :: String.t()
  def cpuset(1), do: "0"
  def cpuset(cpus) when cpus > 1, do: "0-#{cpus - 1}"

  @doc """
  The measurement's cluster, as `Ehos.Dev.Cluster` builds and pushes images to one: its registry is
  the measurement's own.
  """
  @spec cluster() :: Cluster.t()
  def cluster,
    do:
      K3dCluster.ehos(
        name: @name,
        context: context(),
        registry: @registry,
        registry_port: @registry_port,
        subnet: @subnet,
        config_file: Ehos.Dev.path("_build/k3d/#{@name}.yaml")
      )

  @doc """
  The cluster as an installation's target, its console at `Ehos.Dev.Cluster.host/0`, for
  `EhosPlatform.Install`.
  """
  @spec target(module(), (term() -> term())) :: Install.t()
  def target(runner, progress),
    do: %Install{
      context: context(),
      host: Cluster.host(),
      source: Ehos.Dev.source(),
      runner: runner,
      progress: progress,
      # What a refusal tells the developer to run: the local cluster's own task.
      server_command: "mix ehos.cluster"
    }

  @doc """
  Checks that the measurement can start: `GHCR_USERNAME` and `GHCR_TOKEN` in `environment`, an
  `Ehos.Dev.Environment`, no cluster of its name, and ports 443 and its registry's free on
  127.0.0.1. `port_free?` is `EhosPlatform.K3d.Ports.free?/1` unless a test gives another.
  """
  @spec preflight(module(), (pos_integer() -> boolean()), module()) :: :ok | {:error, String.t()}
  def preflight(runner, port_free?, environment) do
    with :ok <- pull_credential(environment),
         :ok <- no_cluster(runner),
         do: ports_free(Enum.reject([443, @registry_port], port_free?))
  end

  defp pull_credential(environment) do
    if Enum.all?(["GHCR_USERNAME", "GHCR_TOKEN"], &(environment.get(&1) not in [nil, ""])),
      do: :ok,
      else:
        {:error,
         "ehos-ledger's images are private on GHCR: set GHCR_USERNAME and GHCR_TOKEN to your " <>
           "GitHub user and a classic token with read:packages (docs/DEVELOPMENT.md)"}
  end

  defp ports_free([]), do: :ok

  defp ports_free([port | _]),
    do:
      {:error,
       "Port #{port} on 127.0.0.1 is in use, and the measurement's cluster needs it. The local " <>
         "cluster takes 443: stop it with `k3d cluster stop ehos` for the run, and start it " <>
         "again with `k3d cluster start ehos` afterwards"}

  defp no_cluster(runner) do
    case runner.run("k3d", ["cluster", "get", @name]) do
      {_output, 0} ->
        {:error,
         "The cluster #{@name} exists, from a run that did not end: delete it with " <>
           "`k3d cluster delete #{@name}`, and measure on a new one"}

      {:error, :not_found} ->
        {:error, "`k3d` is not installed. Run `mix ehos.doctor` to see what is missing"}

      {_output, _status} ->
        :ok
    end
  end

  @doc """
  Creates the cluster from `config` (`k3d_config/2`), written to `dir`, and pins its node to its
  first `cpus` CPUs before anything is installed, so every pod starts with that many.
  """
  @spec create(module(), map(), pos_integer(), Path.t()) :: :ok | {:error, String.t()}
  # The directory is the run's own, under the system's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  def create(runner, config, cpus, dir) do
    path = Path.join(dir, "k3d.json")
    File.write!(path, Jason.encode!(config))

    with :ok <- run(runner, "k3d", ["cluster", "create", "--config", path]) do
      run(runner, "docker", ["update", "--cpuset-cpus", cpuset(cpus), node_container()])
    end
  end

  @doc "Deletes the measurement's cluster and its registry."
  @spec delete(module()) :: :ok | {:error, String.t()}
  def delete(runner), do: run(runner, "k3d", ["cluster", "delete", @name])

  @doc """
  The facts of the machine and the cluster the run measured on: the host's CPU, architecture and
  CPUs, Docker's memory, the node's k3s, and the versions of what ran.
  """
  @spec facts(module(), map()) :: map()
  def facts(runner, images) do
    %{
      "host" => %{
        "cpu" => host_cpu(runner),
        "architecture" => to_string(:erlang.system_info(:system_architecture)),
        "docker" => docker_info(runner)
      },
      "versions" =>
        Map.merge(images, %{
          "k3s" =>
            output(runner, "kubectl", [
              "--context",
              context(),
              "get",
              "nodes",
              "--output",
              "jsonpath={.items[0].status.nodeInfo.kubeletVersion}"
            ]),
          "chart" => chart_version(),
          "ehos_platform" => to_string(Application.spec(:ehos_platform, :vsn)),
          "ehosctl" => Ehosctl.version(),
          "commit" => output(runner, "git", ["rev-parse", "HEAD"])
        })
    }
  end

  defp host_cpu(runner) do
    case :os.type() do
      {:unix, :darwin} -> output(runner, "sysctl", ["-n", "machdep.cpu.brand_string"])
      _other -> lscpu_model(output(runner, "lscpu", []))
    end
  end

  defp lscpu_model(nil), do: nil

  defp lscpu_model(output) do
    Enum.find_value(String.split(output, "\n"), fn line ->
      case String.split(line, ":", parts: 2) do
        ["Model name", model] -> String.trim(model)
        _other -> nil
      end
    end)
  end

  defp docker_info(runner) do
    with text when is_binary(text) <-
           output(runner, "docker", ["info", "--format", "{{.NCPU}} {{.MemTotal}}"]),
         [cpus, memory] <- String.split(text),
         {cpus, ""} <- Integer.parse(cpus),
         {memory, ""} <- Integer.parse(memory) do
      %{"cpus" => cpus, "memory_mib" => Report.mib(memory)}
    else
      _unread -> nil
    end
  end

  # The checkout's own chart, at a fixed path.
  # sobelow_skip ["Traversal.FileModule"]
  defp chart_version do
    "deploy/charts/ehos/Chart.yaml"
    |> Ehos.Dev.path()
    |> YamlElixir.read_from_file!()
    |> Map.get("version")
  end

  @doc """
  The values EHOS's release was installed with, as `helm get values` gives them, without the
  cluster's CA certificate: the chart's defaults are not among them, so they say what the run
  changed.
  """
  @spec values(module()) :: {:ok, map()} | {:error, String.t()}
  def values(runner) do
    args = ["--kube-context", context(), "get", "values", "ehos", "-n", @namespace, "-o", "json"]

    case runner.run("helm", args) do
      {output, 0} -> decoded_values(Jason.decode(output))
      result -> failure("helm", result)
    end
  end

  # The cluster's CA certificate is a value the installer sets, which says nothing of the run.
  defp decoded_values({:ok, values}) when is_map(values) do
    case values do
      %{"environments" => %{} = environments} ->
        {:ok, %{values | "environments" => Map.delete(environments, "caCertificate")}}

      _other ->
        {:ok, values}
    end
  end

  defp decoded_values(_other),
    do: {:error, "helm gave the release's values in a form this does not read"}

  @doc """
  Adds `run` to the file at `path`, as `Ehos.Dev.ReferenceUsage.Report.add_run/2` does: to the runs
  already there, or, with `new?`, to none. Returns the run as the file numbered it.
  """
  @spec write(Path.t(), run(), boolean()) :: {:ok, run()} | {:error, String.t()}
  # The path is this checkout's file, or one a developer names on the command line.
  # sobelow_skip ["Traversal.FileModule"]
  def write(path, run, new?) do
    existing =
      if not new? and File.exists?(path), do: path |> File.read!() |> Jason.decode!()

    with {:ok, file} <- Report.add_run(existing, run) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, Jason.encode!(file, pretty: true) <> "\n")
      {:ok, List.last(file["runs"])}
    end
  end

  @doc """
  Measures, with these options, and returns the run, as `write/3` takes it:

    * `:cpus` (2) and `:memory` (`"6g"`) — the node's CPUs and memory;
    * `:traffic` — `Ehos.Dev.ReferenceUsage.Traffic.traffic/1`'s options;
    * `:keep` — keep the cluster afterwards, for a look at it, rather than delete it;
    * `:runner`, `:clock`, `:environment`, `:progress` and `:port_free?` — for tests.
  """
  @spec measure(keyword()) :: {:ok, run()} | {:error, String.t()}
  def measure(opts) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    clock = Keyword.get(opts, :clock, ClockImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)
    environment = Keyword.get(opts, :environment, EnvironmentImpl)
    port_free? = Keyword.get(opts, :port_free?, &Ports.free?/1)
    cpus = Keyword.get(opts, :cpus, 2)
    memory = Keyword.get(opts, :memory, "6g")

    with :ok <- preflight(runner, port_free?, environment) do
      ctx = %{
        runner: runner,
        clock: clock,
        environment: environment,
        progress: progress,
        cpus: cpus,
        memory: memory
      }

      try do
        Scenario.run(ctx, Keyword.get(opts, :traffic, []))
      after
        unless opts[:keep], do: deleted(runner, progress)
      end
    end
  end

  # A cluster that could not be deleted is said, with what k3d printed: it holds port 443.
  defp deleted(runner, progress) do
    progress.({:step, "Deleting the cluster #{@name}"})

    case delete(runner) do
      :ok -> :ok
      {:error, reason} -> progress.({:warning, "The cluster #{@name} is still there", reason})
    end
  end

  defp output(runner, program, args) do
    case runner.run(program, args) do
      {text, 0} -> text |> String.trim() |> then(&if(&1 == "", do: nil, else: &1))
      _other -> nil
    end
  end

  @doc false
  # A program run through `runner` that must succeed. Public for Ehos.Dev.ReferenceUsage.Scenario.
  @spec run(module(), String.t(), [String.t()]) :: :ok | {:error, String.t()}
  def run(runner, program, args) do
    case runner.run(program, args) do
      {_output, 0} -> :ok
      result -> failure(program, result)
    end
  end

  defp failure(program, {:error, :not_found}),
    do: {:error, "`#{program}` is not installed. Run `mix ehos.doctor` to see what is missing"}

  defp failure(program, {output, status}),
    do: {:error, "`#{program}` failed with exit status #{status}:\n" <> output}
end

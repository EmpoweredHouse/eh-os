defmodule Ehos.Dev.McpMemory do
  @moduledoc """
  Measures the memory of the MCP server, the `mcp` role (D-214), in a built EHOS image, so the
  chart's `mcp.resources` are set from a measurement (#2212).

  `measure/2` runs the image in Docker as the chart runs it, with 2 CPUs, the least an installation
  has (D-138), since the virtual machine starts one scheduler, and its allocators, for each. It
  reads the container's anonymous memory from its cgroup: what the kernel cannot reclaim, and what
  a pod's limit kills it at. It reads it while the role starts, then once the role has filled its
  two caches to the chart's `maxViews` and `maxCredentials`. Each view is
  `priv/mcp_memory/view.json`, the view of two applications as the Kestrow demo deploys them, each
  decoded again as an answer of the governance plane is.

  The role starts with no governance plane to reach: it asks for none until a request comes. The
  caches are filled through `bin/ehos rpc`, so the container runs the release with Erlang
  distribution on, which the image turns off (`rel/env.sh.eex`); nothing else differs.
  """

  alias EhosPlatform.ClockImpl
  alias EhosPlatform.CommandRunnerImpl

  @max_views 1000
  @max_credentials 5000
  # Samples while the role starts: every half second, for as long as the pod's start can take
  # before it is ready, about the time a Deployment's rollout waits for it.
  @interval 500
  @samples 60
  # After the caches are filled, for the garbage collector and the allocators to settle.
  @settle 3_000
  @mount "/etc/ehos-mcp-memory"

  @typedoc "Anonymous memory, in MiB."
  @type mib :: non_neg_integer()

  @typedoc """
  What `measure/2` read: the most anonymous memory while the role started, what it held once
  started, and what it held with its caches full.
  """
  @type result :: %{start_peak: mib(), started: mib(), full: mib()}

  @doc "The views and the credentials `measure/2` fills the caches with: the chart's defaults."
  @spec filled() :: %{views: pos_integer(), credentials: pos_integer()}
  def filled, do: %{views: @max_views, credentials: @max_credentials}

  @doc """
  Runs `image` with the `mcp` role in a container of its own, measures it, and removes the
  container, whether or not the measurement ended.

  Options: `:runner`, an `EhosPlatform.CommandRunner`; `:clock`, an `EhosPlatform.Clock`; `:dir`,
  the directory the container reads its files from, a new one under the system's temporary
  directory by default.
  """
  @spec measure(String.t(), keyword()) :: {:ok, result()} | {:error, String.t()}
  def measure(image, opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    clock = Keyword.get(opts, :clock, ClockImpl)
    dir = Keyword.get_lazy(opts, :dir, &new_dir/0)
    name = "ehos-mcp-memory-#{System.unique_integer([:positive])}"

    write_files(dir)

    try do
      with :ok <- docker(runner, run_args(name, image, dir)),
           {:ok, start} <- sample(runner, clock, name, @samples, []),
           :ok <- docker(runner, ["exec", name, "/app/bin/ehos", "rpc", fill()]),
           :ok <- clock.sleep(@settle),
           {:ok, full} <- anon(runner, name) do
        {:ok, %{start_peak: Enum.max(start), started: hd(start), full: full}}
      end
    after
      runner.run("docker", ["rm", "--force", name])
    end
  end

  # Under the system's temporary directory, with a name made here.
  # sobelow_skip ["Traversal.FileModule"]
  defp new_dir do
    dir = Path.join(System.tmp_dir!(), "ehos-mcp-memory-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    dir
  end

  # The files the chart mounts, with values the role reads only when a request comes, and the
  # view the caches are filled with. Readable by the image's user.
  # The directory is the developer's own or a new one under the system's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_files(dir) do
    files = %{
      "request-state-key" => Base.encode64(:crypto.strong_rand_bytes(48)),
      "token" => "unused",
      "ca.crt" => "",
      "view.json" => File.read!(Ehos.Dev.path("tools/ehos_dev/priv/mcp_memory/view.json"))
    }

    for {file, content} <- files do
      path = Path.join(dir, file)
      File.write!(path, content)
      File.chmod!(path, 0o644)
    end

    File.chmod!(dir, 0o755)
  end

  @doc false
  # The `docker run` arguments: the role's settings as the chart's defaults give them, and the
  # release started as `bin/server` starts it, with distribution on for `rpc`. Public for its test.
  @spec run_args(String.t(), String.t(), Path.t()) :: [String.t()]
  def run_args(name, image, dir) do
    settings = %{
      "governance" => "https://governance.invalid:4444",
      "governanceCa" => "#{@mount}/ca.crt",
      "tokenFile" => "#{@mount}/token",
      "issuer" => "https://ehos.example.com",
      "requestStateKeyFile" => "#{@mount}/request-state-key",
      "port" => 8080,
      "healthPort" => 4001,
      "maxCredentials" => @max_credentials,
      "maxViews" => @max_views
    }

    ["run", "--detach", "--name", name, "--cpus", "2", "--memory", "2g"] ++
      ["--user", "root", "--volume", "#{dir}:#{@mount}:ro"] ++
      ["--env", "EHOS_ROLE=mcp", "--env", "EHOS_MCP=#{JSON.encode!(settings)}"] ++
      ["--env", "RELEASE_COOKIE=ehos-mcp-memory"] ++
      [
        image,
        "sh",
        "-c",
        ~s(sed -i "s/RELEASE_DISTRIBUTION=none/RELEASE_DISTRIBUTION=sname/" /app/releases/*/env.sh) <>
          " && PHX_SERVER=true exec /app/bin/ehos start"
      ]
  end

  @doc false
  # The code `rpc` runs in the role: each view decoded from its own copy of the JSON, and a
  # credential of a token's size for each person and application, then every process collected.
  # Public for its test.
  @spec fill() :: String.t()
  def fill do
    """
    json = File.read!("#{@mount}/view.json")
    for i <- 1..#{@max_views}, do: Cachex.put(Ehos.Mcp.Views, :crypto.hash(:sha256, "view-\#{i}"), Jason.decode!(json), expire: :timer.minutes(10))
    token = String.duplicate("x", 900)
    for i <- 1..#{@max_credentials}, do: Cachex.put(Ehos.Mcp.Credentials, {:crypto.hash(:sha256, "credential-\#{i}"), "application/production"}, %{token: token <> "\#{i}", expires_in: 300}, expire: :timer.minutes(10))
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    """
  end

  # The most recent sample first.
  defp sample(_runner, _clock, _name, 0, []), do: {:error, "the role's memory could not be read"}
  defp sample(_runner, _clock, _name, 0, samples), do: {:ok, samples}

  defp sample(runner, clock, name, left, samples) do
    :ok = clock.sleep(@interval)

    case anon(runner, name) do
      {:ok, mib} -> sample(runner, clock, name, left - 1, [mib | samples])
      # The container's cgroup is not there yet, in the first moments.
      {:error, _not_yet} when samples == [] -> sample(runner, clock, name, left - 1, samples)
      {:error, _stopped} = error -> error
    end
  end

  defp anon(runner, name) do
    case runner.run("docker", ["exec", name, "cat", "/sys/fs/cgroup/memory.stat"]) do
      {stat, 0} -> parse_anon(stat)
      {:error, :not_found} -> {:error, "`docker` is not installed"}
      {output, status} -> {:error, "reading the role's memory failed (#{status}):\n#{output}"}
    end
  end

  @doc false
  # The `anon` line of a cgroup v2 `memory.stat`, in MiB. Public for its test.
  @spec parse_anon(String.t()) :: {:ok, mib()} | {:error, String.t()}
  def parse_anon(stat) do
    case Regex.run(~r/^anon (\d+)$/m, stat) do
      [_line, bytes] -> {:ok, div(String.to_integer(bytes), 1_048_576)}
      nil -> {:error, "the container's memory.stat has no anon line: is its cgroup v2?"}
    end
  end

  defp docker(runner, args) do
    case runner.run("docker", args) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, "`docker` is not installed"}
      {output, status} -> {:error, "docker #{hd(args)} failed (#{status}):\n#{output}"}
    end
  end
end

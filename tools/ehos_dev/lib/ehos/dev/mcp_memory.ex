defmodule Ehos.Dev.McpMemory do
  @moduledoc """
  Measures the memory of the MCP server, the `mcp` role (D-214), in a built EHOS image, so the
  chart's `mcp.resources` are set from a measurement (#2212).

  `measure/2` runs the image in Docker with the `mcp` role and the chart's CPU limit of 500m, as on
  a node with a set number of CPUs (2 by default, the least an installation has, D-138). The
  virtual machine starts one scheduler, with allocators of its own, for each CPU of the node, not
  of its limit, so a node with more CPUs uses more memory. Docker shows the container every CPU of
  its host whatever its CPU set, so the node's count is given to the virtual machine as `+S`.

  It reads the container's anonymous memory from its cgroup. That is most of what a pod's memory
  limit counts; the limit also counts the page cache and the kernel's memory. It reads it 150 times
  while the role starts, 200 milliseconds apart plus the time each `docker exec` takes, then once
  the role has filled its two caches to the chart's `maxViews` and `maxCredentials`. Each view is `priv/mcp_memory/view.json`, the view of two applications as the
  Kestrow demo deploys them, each decoded again as an answer of the governance plane is. Each
  credential is 900 bytes, an estimate of a signed access token.

  The role starts with no governance plane to reach: it asks for none until a request comes. The
  caches are filled through `bin/ehos rpc`, so the container runs the release with Erlang
  distribution on, which the image turns off (`rel/env.sh.eex`), as root, with no network, and with
  a random cookie. The figures are therefore a little above a pod's: epmd runs beside the role.
  """

  alias EhosPlatform.ClockImpl
  alias EhosPlatform.CommandRunnerImpl

  @max_views 1000
  @max_credentials 5000
  # Samples while the role starts: 150, 200 milliseconds apart plus a `docker exec` each, so 30
  # seconds at least, more than a pod of the chart takes to start and be ready.
  @interval 200
  @samples 150
  # After the caches are filled, for the garbage collector and the allocators to settle.
  @settle 3_000
  # The most the fill may take; a role that does not answer ends the measurement.
  @fill_seconds 300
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

  @doc "The prefix of the container's name, which `docker ps` shows while a measurement runs."
  @spec container_prefix() :: String.t()
  def container_prefix, do: "ehos-mcp-memory-"

  @doc """
  Runs `image` with the `mcp` role in a container of its own, measures it, and removes the
  container, and the files it read, whether or not the measurement ended. A measurement that fails
  says why, with the end of the role's log. A container Docker did not remove fails the
  measurement too, and is named, so it can be removed by hand; when the measurement raises, exits
  or throws, a warning names it instead.

  Options: `:cpus`, the CPUs of the node measured for, 2 by default; `:runner`, an
  `EhosPlatform.CommandRunner`; `:clock`, an `EhosPlatform.Clock`; `:dir`, the directory the
  container reads its files from, kept afterwards, a new one under the system's temporary
  directory by default, removed afterwards.
  """
  @spec measure(String.t(), keyword()) :: {:ok, result()} | {:error, String.t()}
  def measure(image, opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    clock = Keyword.get(opts, :clock, ClockImpl)
    cpus = Keyword.get(opts, :cpus, 2)
    {dir, made?} = if dir = opts[:dir], do: {dir, false}, else: {new_dir(), true}
    name = container_prefix() <> random()

    try do
      write_files(dir)
      measured = run(runner, clock, name, image, dir, cpus)
      merged(measured, remove(runner, name))
    catch
      # An exception, an exit or a throw: the container is removed, or named, before it goes on.
      kind, reason ->
        with {:error, left} <- remove(runner, name), do: IO.warn(left, [])
        :erlang.raise(kind, reason, __STACKTRACE__)
    after
      if made?, do: File.rm_rf!(dir)
    end
  end

  defp run(runner, clock, name, image, dir, cpus) do
    with :ok <- docker(runner, run_args(name, image, dir, cpus)),
         {:ok, start} <- sample(runner, clock, name, @samples, [], nil),
         :ok <-
           filled(docker(runner, ["exec", name, "timeout", "#{@fill_seconds}"] ++ rpc(fill()))),
         :ok <- clock.sleep(@settle),
         {:ok, full} <- anon(runner, name) do
      {:ok, %{start_peak: Enum.max(start), started: hd(start), full: full}}
    else
      {:error, reason} -> {:error, reason <> logs(runner, name)}
    end
  end

  # A container left behind keeps its memory and CPUs on the Docker host, so it is named. Docker
  # answers "No such container" when `docker run` never made it.
  defp remove(runner, name) do
    case runner.run("docker", ["rm", "--force", name]) do
      {_output, 0} -> :ok
      {:error, :not_found} -> :ok
      {output, status} -> left(output, status, name)
    end
  end

  defp left(output, status, name) do
    if output =~ ~r/no such container/i,
      do: :ok,
      else:
        {:error,
         "Docker did not remove the container #{name} (#{status}):\n#{output}" <>
           "Remove it with `docker rm -f #{name}`."}
  end

  defp merged(measured, :ok), do: measured
  defp merged({:ok, _result}, {:error, left}), do: {:error, left}
  defp merged({:error, reason}, {:error, left}), do: {:error, reason <> "\n" <> left}

  # Hexadecimal, so a cookie never starts with `-`, which `erl` would read as a flag.
  defp random, do: Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)

  # A new directory under the system's temporary directory, with a random name; `File.mkdir!`
  # fails rather than take one that is already there.
  # sobelow_skip ["Traversal.FileModule"]
  defp new_dir do
    dir = Path.join(System.tmp_dir!(), container_prefix() <> random())
    File.mkdir!(dir)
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
  # The `docker run` arguments: a scheduler for each of `cpus` CPUs, the chart's CPU limit, the
  # role's settings as the chart's defaults give them, and the release started as `bin/server`
  # starts it, with distribution on for `rpc`. Public for its test.
  @spec run_args(String.t(), String.t(), Path.t(), pos_integer()) :: [String.t()]
  def run_args(name, image, dir, cpus) do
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

    ["run", "--detach", "--name", name, "--network", "none"] ++
      ["--cpus", "0.5", "--memory", "2g", "--env", "ELIXIR_ERL_OPTIONS=+S #{cpus}"] ++
      ["--user", "root", "--volume", "#{dir}:#{@mount}:ro"] ++
      ["--env", "EHOS_ROLE=mcp", "--env", "EHOS_MCP=#{JSON.encode!(settings)}"] ++
      ["--env", "RELEASE_COOKIE=#{random()}"] ++
      [
        image,
        "sh",
        "-c",
        ~s(sed -i "s/RELEASE_DISTRIBUTION=none/RELEASE_DISTRIBUTION=sname/" /app/releases/*/env.sh) <>
          " && PHX_SERVER=true exec /app/bin/ehos start"
      ]
  end

  defp rpc(code), do: ["/app/bin/ehos", "rpc", code]

  # `timeout` ends the fill with status 124, and prints nothing.
  defp filled({:error, "docker exec failed (124):" <> _output}),
    do: {:error, "the role did not fill its caches within #{@fill_seconds} seconds"}

  defp filled(result), do: result

  @doc false
  # The code `rpc` runs in the role: each view decoded from its own copy of the JSON under a
  # token's hash, as `Ehos.Mcp.Access` keeps it, and a credential for each person and application,
  # then every process collected. It raises, so `rpc` fails, unless both caches are full.
  # Public for its test.
  @spec fill() :: String.t()
  def fill do
    """
    json = File.read!("#{@mount}/view.json")
    for i <- 1..#{@max_views}, do: {:ok, true} = Cachex.put(Ehos.Mcp.Views, :crypto.hash(:sha256, "view-\#{i}"), Jason.decode!(json), expire: :timer.minutes(10))
    token = String.duplicate("x", 900)
    for i <- 1..#{@max_credentials}, do: {:ok, true} = Cachex.put(Ehos.Mcp.Credentials, {:crypto.hash(:sha256, "credential-\#{i}"), "https://application-\#{i}.example.com"}, token <> "\#{i}", expire: :timer.minutes(10))
    {:ok, #{@max_views}} = Cachex.size(Ehos.Mcp.Views)
    {:ok, #{@max_credentials}} = Cachex.size(Ehos.Mcp.Credentials)
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    """
  end

  # The most recent sample first. Until the first sample, a failed read is the container still
  # starting; the last such failure is the reason when none ever succeeds.
  defp sample(_runner, _clock, _name, 0, [], last), do: {:error, last}
  defp sample(_runner, _clock, _name, 0, samples, _last), do: {:ok, samples}

  defp sample(runner, clock, name, left, samples, last) do
    :ok = clock.sleep(@interval)

    case anon(runner, name) do
      {:ok, mib} -> sample(runner, clock, name, left - 1, [mib | samples], last)
      {:error, reason} when samples == [] -> sample(runner, clock, name, left - 1, [], reason)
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

  # The end of the role's log, which says why it stopped; nothing when Docker cannot give it.
  defp logs(runner, name) do
    case runner.run("docker", ["logs", "--tail", "30", name]) do
      {output, 0} when output != "" -> "\nThe end of the role's log:\n" <> output
      _none -> ""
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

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
  the role has filled its two caches to the chart's `maxViews` and `maxCredentials`. Each entry of
  the views cache is 64 KiB, the most `Ehos.Mcp.Access` keeps of one, so the figure is the cache's
  bound. Each credential is 900 bytes, an estimate of a signed access token.

  Then it reads it as often as it can while the role serves real requests, and keeps the most
  (#2292). Two more containers of the same image run beside the role, on a Docker network of their
  own that reaches nothing else (`priv/mcp_memory/`). One stands for the governance plane and an
  application: it answers every person's view and every command at the role's bounds, 256 KiB each.
  The other sends waves of 8 requests at once, as many as a pod serves, each from a person of its
  own with a signed token and a body of 256 KiB that runs the command. So each request holds its
  body, its view, encoded once, and the application's answer, as JSON and decoded, as the role
  holds them. The measurement fails unless every request is answered. A sample can miss a spike
  shorter than the time between two, so it also reads the cgroup's `memory.peak`, the most the
  kernel saw the container use since it started: an upper bound, since it also counts the start,
  the fill's own virtual machine that `rpc` starts, and the page cache and the kernel's memory, as
  a pod's memory limit does.

  The caches are filled through `bin/ehos rpc`, so the role runs the release with Erlang
  distribution on, which the image turns off (`rel/env.sh.eex`), as root, and with a random cookie.
  The figures are therefore a little above a pod's: epmd runs beside the role.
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
  # The most samples under load: 900, so 3 minutes at least. The waves take about half a minute.
  @load_samples 900
  @mount "/etc/ehos-mcp-memory"
  # Under load: waves of the requests a pod serves at once, its 8 connections, each holding the
  # most the bounds let in: its body (`Ehos.Mcp.Endpoint`), the person's view, which EHOS answers
  # up to `Ehos.SignIn.AssistantExchange.max_view_bytes/0`, and an application's answer
  # (`Ehos.Mcp.Applications`).
  @requests 8
  @waves 10
  @body 262_144
  @view 262_144
  @answer 262_144
  @settings %{
    "governance" => "https://governance:4444",
    "governanceCa" => "#{@mount}/ca.crt",
    "applicationsCa" => "#{@mount}/ca.crt",
    "tokenFile" => "#{@mount}/token",
    "issuer" => "https://ehos.example.com",
    "requestStateKeyFile" => "#{@mount}/request-state-key",
    "port" => 8080,
    "healthPort" => 4001,
    "maxCredentials" => @max_credentials,
    "maxViews" => @max_views
  }

  @typedoc "Anonymous memory, in MiB."
  @type mib :: non_neg_integer()

  @typedoc """
  What `measure/2` read: the most anonymous memory while the role started, what it held once
  started, what it held with its caches full, and the most of its samples while it served the
  requests; and the most memory of any kind its container held since it started, the fill
  included, as the kernel counts it.
  """
  @type result :: %{
          start_peak: mib(),
          started: mib(),
          full: mib(),
          loaded: mib(),
          high_water: mib()
        }

  @doc "The views and the credentials `measure/2` fills the caches with: the chart's defaults."
  @spec filled() :: %{views: pos_integer(), credentials: pos_integer()}
  def filled, do: %{views: @max_views, credentials: @max_credentials}

  @doc """
  The requests `measure/2` sends at once, the waves of them, and the bytes of each part of one.
  """
  @spec held() :: %{
          requests: pos_integer(),
          waves: pos_integer(),
          body: pos_integer(),
          view: pos_integer(),
          answer: pos_integer()
        }
  def held,
    do: %{requests: @requests, waves: @waves, body: @body, view: @view, answer: @answer}

  @doc """
  The prefix of the names of the containers and the network, which `docker ps` and
  `docker network ls` show while a measurement runs.
  """
  @spec container_prefix() :: String.t()
  def container_prefix, do: "ehos-mcp-memory-"

  @doc """
  Runs `image` with the `mcp` role in a container of its own, measures it, and removes the
  containers, their network and the files they read, whether or not the measurement ended. A
  measurement that fails says why, with the end of the role's log. A container or a network Docker
  did not remove fails the measurement too, and is named, so it can be removed by hand; when the
  measurement raises, exits or throws, a warning names it instead.

  Options: `:cpus`, the CPUs of the node measured for, 2 by default; `:runner`, an
  `EhosPlatform.CommandRunner`; `:clock`, an `EhosPlatform.Clock`; `:dir`, the directory the
  containers read their files from, kept afterwards, a new one under the system's temporary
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
      # An exception, an exit or a throw: everything is removed, or named, before it goes on.
      kind, reason ->
        with {:error, left} <- remove(runner, name), do: IO.warn(left, [])
        :erlang.raise(kind, reason, __STACKTRACE__)
    after
      if made?, do: File.rm_rf!(dir)
    end
  end

  defp run(runner, clock, name, image, dir, cpus) do
    with :ok <- docker(runner, ["network", "create", "--internal", name]),
         :ok <- docker(runner, stub_args(name, image, dir)),
         :ok <- docker(runner, run_args(name, image, dir, cpus)),
         {:ok, start} <- sample(runner, clock, name, @samples, [], nil),
         :ok <-
           filled(docker(runner, ["exec", name, "timeout", "#{@fill_seconds}"] ++ rpc(fill()))),
         :ok <- clock.sleep(@settle),
         {:ok, full} <- anon(runner, name),
         :ok <- stub_ready(runner, stub(name)),
         :ok <- docker(runner, client_args(name, image, dir)),
         {:ok, loaded} <- under_load(runner, clock, name, @load_samples, full),
         :ok <- answered(runner, client(name)),
         {:ok, high_water} <- high_water(runner, name) do
      {:ok,
       %{
         start_peak: Enum.max(start),
         started: hd(start),
         full: full,
         loaded: loaded,
         high_water: high_water
       }}
    else
      {:error, reason} -> {:error, reason <> logs(runner, name)}
    end
  end

  defp stub(name), do: name <> "-stub"
  defp client(name), do: name <> "-client"

  # A container or a network left behind keeps memory, CPUs or addresses on the Docker host, so it
  # is named. The containers go first: Docker keeps a network while a container is on it.
  defp remove(runner, name) do
    removals =
      for(container <- [client(name), stub(name), name], do: {["rm", "--force"], container}) ++
        [{["network", "rm"], name}]

    case for {command, object} <- removals,
             {:error, left} <- [removed(runner, command, object)],
             do: left do
      [] -> :ok
      left -> {:error, Enum.join(left, "\n")}
    end
  end

  # Docker answers "No such container" or "network … not found" when `docker run` or
  # `docker network create` never made it.
  defp removed(runner, command, object) do
    case runner.run("docker", command ++ [object]) do
      {_output, 0} -> :ok
      {:error, :not_found} -> :ok
      {output, status} -> left(output, status, command, object)
    end
  end

  defp left(output, status, command, object) do
    kind = if command == ["network", "rm"], do: "network", else: "container"

    if output =~ ~r/no such container|not found/i,
      do: :ok,
      else:
        {:error,
         "Docker did not remove the #{kind} #{object} (#{status}):\n#{output}" <>
           "Remove it with `docker #{Enum.join(command, " ")} #{object}`."}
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

  # The files the containers mount: the role's request-state key, which it checks as it starts,
  # and the token it would present to EHOS; a certificate authority and the stub's certificate for
  # `governance` and `billing`, made for this measurement; and the stub's and the client's code.
  # Readable by the image's user. The directory is the developer's own or a new one under the
  # system's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_files(dir) do
    {ca, certificate, key} = certificates()

    files = %{
      "request-state-key" => Base.encode64(:crypto.strong_rand_bytes(48)),
      "token" => "unused",
      "ca.crt" => ca,
      "stub.crt" => certificate,
      "stub.key" => key,
      "stub.exs" => File.read!(Application.app_dir(:ehos_dev, "priv/mcp_memory/stub.exs")),
      "client.exs" => File.read!(Application.app_dir(:ehos_dev, "priv/mcp_memory/client.exs"))
    }

    for {file, content} <- files do
      path = Path.join(dir, file)
      File.write!(path, content)
      File.chmod!(path, 0o644)
    end

    File.chmod!(dir, 0o755)
  end

  # A certificate authority and a certificate it signed for the stub's two names, as PEM. Neither
  # leaves the measurement's directory.
  defp certificates do
    names = {:Extension, {2, 5, 29, 17}, false, [dNSName: ~c"governance", dNSName: ~c"billing"]}
    # secp256r1, by its OID, as `pkix_test_data/1`'s spec takes a curve.
    key = [digest: :sha256, key: {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}}]

    data = :public_key.pkix_test_data(%{root: key, peer: key ++ [extensions: [names]]})
    {:ECPrivateKey, der} = data[:key]

    {:public_key.pem_encode(for der <- data[:cacerts], do: {:Certificate, der, :not_encrypted}),
     :public_key.pem_encode([{:Certificate, data[:cert], :not_encrypted}]),
     :public_key.pem_encode([{:ECPrivateKey, der, :not_encrypted}])}
  end

  @doc false
  # The role's `docker run` arguments: a scheduler for each of `cpus` CPUs, the chart's CPU limit,
  # the measurement's network, where the client finds it as `mcp`, the role's settings as the
  # chart's defaults give them, and the release started as `bin/server` starts it, with
  # distribution on for `rpc`. Public for its test.
  @spec run_args(String.t(), String.t(), Path.t(), pos_integer()) :: [String.t()]
  def run_args(name, image, dir, cpus) do
    ["run", "--detach", "--name", name, "--network", name, "--network-alias", "mcp"] ++
      ["--cpus", "0.5", "--memory", "2g", "--env", "ELIXIR_ERL_OPTIONS=+S #{cpus}"] ++
      ["--user", "root", "--volume", "#{dir}:#{@mount}:ro"] ++
      role_env() ++
      ["--env", "RELEASE_COOKIE=#{random()}"] ++
      [
        image,
        "sh",
        "-c",
        ~s(sed -i "s/RELEASE_DISTRIBUTION=none/RELEASE_DISTRIBUTION=sname/" /app/releases/*/env.sh) <>
          " && PHX_SERVER=true exec /app/bin/ehos start"
      ]
  end

  @doc false
  # The stub's `docker run` arguments: on the measurement's network as `governance` and `billing`,
  # answering a view and an answer of the bounds' size. Public for its test.
  @spec stub_args(String.t(), String.t(), Path.t()) :: [String.t()]
  def stub_args(name, image, dir) do
    ["run", "--detach", "--name", stub(name), "--network", name] ++
      ["--network-alias", "governance", "--network-alias", "billing"] ++
      ["--volume", "#{dir}:#{@mount}:ro"] ++
      role_env() ++
      ["--env", "VIEW_BYTES=#{@view}", "--env", "ANSWER_BYTES=#{@answer}"] ++
      [image, "/app/bin/ehos", "eval", ~s|Code.eval_file("#{@mount}/stub.exs")|]
  end

  @doc false
  # The client's `docker run` arguments: on the measurement's network, sending the waves of
  # requests. Public for its test.
  @spec client_args(String.t(), String.t(), Path.t()) :: [String.t()]
  def client_args(name, image, dir) do
    ["run", "--detach", "--name", client(name), "--network", name] ++
      ["--volume", "#{dir}:#{@mount}:ro"] ++
      role_env() ++
      ["--env", "WAVES=#{@waves}", "--env", "REQUESTS=#{@requests}"] ++
      ["--env", "BODY_BYTES=#{@body}"] ++
      [image, "/app/bin/ehos", "eval", ~s|Code.eval_file("#{@mount}/client.exs")|]
  end

  # The image reads its runtime configuration for `bin/ehos eval` too, which asks for a role's
  # settings; the stub and the client take the role's.
  defp role_env, do: ["--env", "EHOS_ROLE=mcp", "--env", "EHOS_MCP=#{JSON.encode!(@settings)}"]

  defp rpc(code), do: ["/app/bin/ehos", "rpc", code]

  # `timeout` ends the fill with status 124, and prints nothing.
  defp filled({:error, "docker exec failed (124):" <> _output}),
    do: {:error, "the role did not fill its caches within #{@fill_seconds} seconds"}

  defp filled(result), do: result

  @doc false
  # The code `rpc` runs in the role: the views cache filled to its bound, each entry a binary of
  # 64 KiB, the most `Ehos.Mcp.Access` keeps of a view or a document, compressed, and a credential
  # for each person and application, then every process collected. It raises, so `rpc` fails,
  # unless both caches are full.
  # Public for its test.
  @spec fill() :: String.t()
  def fill do
    """
    for i <- 1..#{@max_views}, do: {:ok, true} = Cachex.put(Ehos.Mcp.Views, :crypto.hash(:sha256, "view-\#{i}"), :crypto.strong_rand_bytes(65_536), expire: :timer.minutes(10))
    token = String.duplicate("x", 900)
    for i <- 1..#{@max_credentials}, do: {:ok, true} = Cachex.put(Ehos.Mcp.Credentials, {:crypto.hash(:sha256, "credential-\#{i}"), "https://application-\#{i}.example.com"}, token <> "\#{i}", expire: :timer.minutes(10))
    {:ok, #{@max_views}} = Cachex.size(Ehos.Mcp.Views)
    {:ok, #{@max_credentials}} = Cachex.size(Ehos.Mcp.Credentials)
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    """
  end

  # The stub had the role's start and fill to start; its log says when it is ready.
  defp stub_ready(runner, stub) do
    case runner.run("docker", ["logs", stub]) do
      {output, 0} ->
        if output =~ "ehos-mcp-memory: stub ready",
          do: :ok,
          else: {:error, "the stub did not start:\n#{tail(output)}"}

      {:error, :not_found} ->
        {:error, "`docker` is not installed"}

      {output, status} ->
        {:error, "reading the stub's log failed (#{status}):\n#{output}"}
    end
  end

  # The most memory the role held until the client stopped, read after each wait, so the last read
  # is after the last request.
  defp under_load(_runner, _clock, _name, 0, _peak),
    do:
      {:error, "the requests did not end within #{div(@load_samples * @interval, 1_000)} seconds"}

  defp under_load(runner, clock, name, left, peak) do
    :ok = clock.sleep(@interval)

    with {:ok, mib} <- anon(runner, name),
         {:ok, running?} <- running?(runner, client(name)) do
      if running?,
        do: under_load(runner, clock, name, left - 1, max(peak, mib)),
        else: {:ok, max(peak, mib)}
    end
  end

  defp running?(runner, container) do
    case runner.run("docker", ["inspect", "--format", "{{.State.Running}}", container]) do
      {"true\n", 0} -> {:ok, true}
      {"false\n", 0} -> {:ok, false}
      {:error, :not_found} -> {:error, "`docker` is not installed"}
      {output, status} -> {:error, "reading the client's state failed (#{status}):\n#{output}"}
    end
  end

  # Every request answered, or the measurement is not of the requests it says.
  defp answered(runner, client) do
    case runner.run("docker", ["logs", client]) do
      {output, 0} -> outcomes(output)
      {:error, :not_found} -> {:error, "`docker` is not installed"}
      {output, status} -> {:error, "reading the client's log failed (#{status}):\n#{output}"}
    end
  end

  # The client's last line says how its requests ended; a client that crashed says why instead.
  defp outcomes(output) do
    case Regex.run(~r/^ehos-mcp-memory: outcomes (\{.*\})$/m, output) do
      [_line, json] -> all_answered(JSON.decode!(json), @requests * @waves, json)
      nil -> {:error, "the client said nothing of its requests:\n#{tail(output)}"}
    end
  end

  # The most memory of any kind the role's cgroup held since it started, in MiB.
  defp high_water(runner, name) do
    with {output, 0} <- runner.run("docker", ["exec", name, "cat", "/sys/fs/cgroup/memory.peak"]),
         {bytes, "\n"} <- Integer.parse(output) do
      {:ok, div(bytes, 1_048_576)}
    else
      {:error, :not_found} ->
        {:error, "`docker` is not installed"}

      {output, status} when is_integer(status) ->
        {:error, "reading the role's peak failed (#{status}):\n#{output}"}

      _other ->
        {:error, "the container's memory.peak is not a number: is its cgroup v2?"}
    end
  end

  defp all_answered(%{"answered" => total} = outcomes, total, _json) when map_size(outcomes) == 1,
    do: :ok

  defp all_answered(_outcomes, _total, json),
    do: {:error, "not every request was answered: #{json}"}

  defp tail(output), do: output |> String.split("\n") |> Enum.take(-30) |> Enum.join("\n")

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

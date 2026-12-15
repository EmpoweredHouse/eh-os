defmodule Ehos.Dev.McpMemoryTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.McpMemory

  @moduletag :tmp_dir

  setup :verify_on_exit!

  setup do
    stub(ClockMock, :sleep, fn _milliseconds -> :ok end)
    %{docker: measured_docker()}
  end

  test "reads the most memory while the role starts, what it holds once started, with its caches full, and while it serves the requests",
       %{tmp_dir: dir, docker: docker} do
    test = self()

    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "timeout", "300", "/app/bin/ehos", "rpc", code] = args ->
        send(test, {:rpc, code})
        docker.("docker", args)

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:ok, %{start_peak: 241, started: 220, full: 269, loaded: 330, high_water: 352}}

    fill = McpMemory.fill()
    assert_received {:rpc, ^fill}

    assert File.read!(Path.join(dir, "request-state-key")) =~ ~r/\A[A-Za-z0-9+\/]{64}\z/

    for script <- ["stub.exs", "client.exs"] do
      assert {:ok, _quoted} = dir |> Path.join(script) |> File.read!() |> Code.string_to_quoted()
    end
  end

  test "makes a certificate authority and a certificate it signed for the stub's two names",
       %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn "docker", _args -> {"", 1} end)

    assert {:error, _failed} =
             McpMemory.measure("ehos:measure", runner: CommandRunnerMock, dir: dir)

    [{:Certificate, certificate, :not_encrypted}] =
      :public_key.pem_decode(File.read!(Path.join(dir, "stub.crt")))

    authorities =
      for {:Certificate, der, :not_encrypted} <-
            :public_key.pem_decode(File.read!(Path.join(dir, "ca.crt"))),
          do: der

    assert {:ok, _path} =
             :public_key.pkix_path_validation(
               List.last(authorities),
               Enum.reverse(authorities) |> tl() |> Enum.concat([certificate]),
               []
             )

    assert :public_key.pkix_verify_hostname(certificate, dns_id: ~c"governance")
    assert :public_key.pkix_verify_hostname(certificate, dns_id: ~c"billing")
    refute :public_key.pkix_verify_hostname(certificate, dns_id: ~c"mcp")

    assert [{:ECPrivateKey, _der, :not_encrypted}] =
             :public_key.pem_decode(File.read!(Path.join(dir, "stub.key")))
  end

  test "fails unless every request was answered", %{tmp_dir: dir, docker: docker} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["logs", "ehos-mcp-memory-" <> _client = container] = args ->
        if String.ends_with?(container, "-client"),
          do: {~s(ehos-mcp-memory: outcomes {"answered":79,"status 503":1}\n), 0},
          else: docker.("docker", args)

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, ~s(not every request was answered: {"answered":79,"status 503":1})}
  end

  test "says when the client stopped without saying how its requests ended", %{
    tmp_dir: dir,
    docker: docker
  } do
    stub(CommandRunnerMock, :run, fn
      "docker", ["logs", "ehos-mcp-memory-" <> _client = container] = args ->
        if String.ends_with?(container, "-client"),
          do: {"** (MatchError) no match\n", 0},
          else: docker.("docker", args)

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "the client said nothing of its requests:\n** (MatchError) no match\n"}
  end

  test "says when the client's log could not be read", %{tmp_dir: dir, docker: docker} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["logs", "ehos-mcp-memory-" <> _client = container] = args ->
        if String.ends_with?(container, "-client"),
          do: {"Error: No such container\n", 1},
          else: docker.("docker", args)

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "reading the client's log failed (1):\nError: No such container\n"}
  end

  test "says when the cgroup gives no peak", %{tmp_dir: dir, docker: docker} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "cat", "/sys/fs/cgroup/memory.peak"] ->
        {"cat: can't open '/sys/fs/cgroup/memory.peak': No such file or directory\n", 1}

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error,
              "reading the role's peak failed (1):\n" <>
                "cat: can't open '/sys/fs/cgroup/memory.peak': No such file or directory\n"}
  end

  test "says when the stub did not start, with the end of its log", %{
    tmp_dir: dir,
    docker: docker
  } do
    stub(CommandRunnerMock, :run, fn
      "docker", ["logs", "ehos-mcp-memory-" <> _stub = container] = args ->
        if String.ends_with?(container, "-stub"),
          do: {"** (File.Error) could not read file\n", 0},
          else: docker.("docker", args)

      command, args ->
        docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "the stub did not start:\n** (File.Error) could not read file\n"}
  end

  test "says when the requests did not end in time", %{tmp_dir: dir, docker: docker} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["inspect" | _args] -> {"true\n", 0}
      command, args -> docker.(command, args)
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "the requests did not end within 180 seconds"}
  end

  test "says why the role stopped, from the end of its log, and removes everything",
       %{tmp_dir: dir} do
    test = self()

    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "cat", _stat] ->
        {"Error: container is not running\n", 1}

      "docker", ["logs", "--tail", "30", _name] ->
        {"cannot start the mcp role: EHOS_MCP is not set\n", 0}

      "docker", [remove, _how, object] when remove in ["rm", "network"] ->
        send(test, {:removed, object})
        {"", 0}

      "docker", _args ->
        {"", 0}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error,
              "reading the role's memory failed (1):\nError: container is not running\n" <>
                "\nThe end of the role's log:\ncannot start the mcp role: EHOS_MCP is not set\n"}

    assert_received {:removed, client}
    assert_received {:removed, stub}
    assert_received {:removed, role}
    assert_received {:removed, network}
    assert client == role <> "-client"
    assert stub == role <> "-stub"
    assert network == role
  end

  test "says the last reason when the role's memory is never read", %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["exec" | _args] -> {"Error: No such container\n", 1}
      "docker", ["logs" | _args] -> {"", 1}
      "docker", _args -> {"", 0}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "reading the role's memory failed (1):\nError: No such container\n"}
  end

  test "fails when the caches could not be filled, as the fill's own checks make rpc fail",
       %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "cat", _stat] -> {"anon 1048576\n", 0}
      "docker", ["exec", _name, "timeout" | _rpc] -> {"** (MatchError) {:ok, 0}\n", 1}
      "docker", ["logs" | _args] -> {"", 0}
      "docker", _args -> {"", 0}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "docker exec failed (1):\n** (MatchError) {:ok, 0}\n"}
  end

  test "fails a measurement whose container or network Docker did not remove, and names each",
       %{tmp_dir: dir, docker: docker} do
    test = self()

    stub(CommandRunnerMock, :run, fn
      "docker", ["rm", "--force", name] ->
        send(test, {:name, name})
        {"Error response from daemon: device or resource busy\n", 1}

      "docker", ["network", "rm", name] ->
        {"Error response from daemon: #{name} has active endpoints\n", 1}

      command, args ->
        docker.(command, args)
    end)

    assert {:error, message} =
             McpMemory.measure("ehos:measure",
               runner: CommandRunnerMock,
               clock: ClockMock,
               dir: dir
             )

    assert_received {:name, client}
    assert_received {:name, stub}
    assert_received {:name, name}

    assert message ==
             Enum.map_join([client, stub, name], "\n", fn container ->
               "Docker did not remove the container #{container} (1):\n" <>
                 "Error response from daemon: device or resource busy\n" <>
                 "Remove it with `docker rm --force #{container}`."
             end) <>
               "\nDocker did not remove the network #{name} (1):\n" <>
               "Error response from daemon: #{name} has active endpoints\n" <>
               "Remove it with `docker network rm #{name}`."
  end

  test "adds what Docker did not remove to the reason a measurement failed",
       %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["exec" | _args] ->
        {"Error: No such exec\n", 1}

      "docker", ["logs" | _args] ->
        {"", 1}

      "docker", ["rm", "--force", "ehos-mcp-memory-" <> _role = name] ->
        if String.ends_with?(name, "-stub"), do: {"busy\n", 1}, else: {"", 0}

      "docker", _args ->
        {"", 0}
    end)

    assert {:error, message} =
             McpMemory.measure("ehos:measure",
               runner: CommandRunnerMock,
               clock: ClockMock,
               dir: dir
             )

    assert message =~
             ~r/\Areading the role's memory failed \(1\):\nError: No such exec\n\nDocker did not remove the container ehos-mcp-memory-[0-9a-f]{24}-stub \(1\):\nbusy\nRemove it with `docker rm --force ehos-mcp-memory-[0-9a-f]{24}-stub`.\z/
  end

  test "takes a container or a network Docker no longer has as removed", %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["network", "create" | _args] -> {"", 0}
      "docker", ["run" | _args] -> {"pull access denied\n", 1}
      "docker", ["logs" | _args] -> {"", 1}
      "docker", ["rm", "--force", name] -> {"Error: no such container: #{name}\n", 1}
      "docker", ["network", "rm", name] -> {"Error: network #{name} not found\n", 1}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "docker run failed (1):\npull access denied\n"}
  end

  test "removes the containers, or names them, when the measurement raises", %{tmp_dir: dir} do
    test = self()
    stub(ClockMock, :sleep, fn _milliseconds -> raise "the clock stopped" end)

    stub(CommandRunnerMock, :run, fn
      "docker", ["run" | _args] ->
        {"", 0}

      "docker", ["rm", "--force", name] ->
        send(test, {:removed, name})
        {if(String.ends_with?(name, "-client"), do: "", else: "busy\n"), 1}

      "docker", ["network" | _args] ->
        {"", 0}
    end)

    warning =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert_raise RuntimeError, "the clock stopped", fn ->
          McpMemory.measure("ehos:measure", runner: CommandRunnerMock, clock: ClockMock, dir: dir)
        end
      end)

    assert_received {:removed, _client}
    assert_received {:removed, _stub}
    assert_received {:removed, name}
    assert warning =~ "Docker did not remove the container #{name} (1)"
  end

  test "removes the containers when the measurement exits", %{tmp_dir: dir} do
    test = self()
    stub(ClockMock, :sleep, fn _milliseconds -> exit(:stopped) end)

    stub(CommandRunnerMock, :run, fn
      "docker", ["run" | _args] ->
        {"", 0}

      "docker", ["rm", "--force", name] ->
        send(test, {:removed, name})
        {"", 0}

      "docker", ["network" | _args] ->
        {"", 0}
    end)

    assert catch_exit(
             McpMemory.measure("ehos:measure",
               runner: CommandRunnerMock,
               clock: ClockMock,
               dir: dir
             )
           ) == :stopped

    assert_received {:removed, _name}
  end

  test "says when the role did not fill its caches in time", %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "cat", _stat] -> {"anon 1048576\n", 0}
      "docker", ["exec", _name, "timeout" | _rpc] -> {"", 124}
      "docker", ["logs" | _args] -> {"", 0}
      "docker", _args -> {"", 0}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "the role did not fill its caches within 300 seconds"}
  end

  test "removes the directory it made for the container's files" do
    test = self()

    stub(CommandRunnerMock, :run, fn
      "docker", ["run" | args] ->
        [mount] = for arg <- args, String.ends_with?(arg, ":/etc/ehos-mcp-memory:ro"), do: arg
        send(test, {:dir, String.replace_suffix(mount, ":/etc/ehos-mcp-memory:ro", "")})
        {"", 1}

      "docker", _args ->
        {"", 0}
    end)

    assert {:error, "docker run failed (1):\n"} =
             McpMemory.measure("ehos:measure", runner: CommandRunnerMock, clock: ClockMock)

    assert_received {:dir, dir}
    refute File.exists?(dir)
  end

  test "says when Docker is missing", %{tmp_dir: dir} do
    stub(CommandRunnerMock, :run, fn "docker", _args -> {:error, :not_found} end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "`docker` is not installed"}
  end

  test "runs the role with a scheduler for each CPU of the node, the chart's CPU limit, on the measurement's network as mcp, and distribution on" do
    args = McpMemory.run_args("ehos-mcp-memory-1", "ehos:measure", "/tmp/m", 8)

    assert ["run", "--detach", "--name", "ehos-mcp-memory-1" | _rest] = args
    assert ["--network", "ehos-mcp-memory-1"] == after_flag(args, "--network")
    assert ["--network-alias", "mcp"] == after_flag(args, "--network-alias")
    assert "ELIXIR_ERL_OPTIONS=+S 8" in args
    assert ["--cpus", "0.5"] == after_flag(args, "--cpus")
    assert "EHOS_ROLE=mcp" in args
    assert "ehos:measure" in args

    assert %{
             "maxViews" => 1000,
             "maxCredentials" => 5000,
             "governance" => "https://governance:4444",
             "applicationsCa" => "/etc/ehos-mcp-memory/ca.crt"
           } = settings(args)

    cookies = for arg <- args, String.starts_with?(arg, "RELEASE_COOKIE="), do: arg
    assert [_one] = cookies

    refute cookies ==
             for(
               arg <- McpMemory.run_args("n", "i", "/d", 2),
               String.starts_with?(arg, "RELEASE_COOKIE="),
               do: arg
             )

    assert List.last(args) =~ "RELEASE_DISTRIBUTION=sname"
  end

  test "runs the stub on the measurement's network as governance and billing, answering at the bounds" do
    args = McpMemory.stub_args("ehos-mcp-memory-1", "ehos:measure", "/tmp/m")

    assert [
             "run",
             "--detach",
             "--name",
             "ehos-mcp-memory-1-stub",
             "--network",
             "ehos-mcp-memory-1"
           ] ==
             Enum.take(args, 6)

    assert ["--network-alias", "governance", "--network-alias", "billing"] ==
             args |> Enum.drop_while(&(&1 != "--network-alias")) |> Enum.take(4)

    assert "VIEW_BYTES=262144" in args
    assert "ANSWER_BYTES=262144" in args
    assert %{"maxViews" => 1000} = settings(args)

    assert [
             "ehos:measure",
             "/app/bin/ehos",
             "eval",
             ~s|Code.eval_file("/etc/ehos-mcp-memory/stub.exs")|
           ] ==
             Enum.take(args, -4)
  end

  test "runs the client on the measurement's network, sending waves of 8 requests of the bounds' size" do
    args = McpMemory.client_args("ehos-mcp-memory-1", "ehos:measure", "/tmp/m")

    assert [
             "run",
             "--detach",
             "--name",
             "ehos-mcp-memory-1-client",
             "--network",
             "ehos-mcp-memory-1"
           ] ==
             Enum.take(args, 6)

    assert "WAVES=10" in args
    assert "REQUESTS=8" in args
    assert "BODY_BYTES=262144" in args

    assert [
             "ehos:measure",
             "/app/bin/ehos",
             "eval",
             ~s|Code.eval_file("/etc/ehos-mcp-memory/client.exs")|
           ] ==
             Enum.take(args, -4)
  end

  test "makes a cookie erl never reads as a flag" do
    for _run <- 1..200 do
      "RELEASE_COOKIE=" <> cookie =
        "n"
        |> McpMemory.run_args("i", "/d", 2)
        |> Enum.find(&String.starts_with?(&1, "RELEASE_COOKIE="))

      assert cookie =~ ~r/\A[0-9a-f]{24}\z/
    end
  end

  test "fills both caches of the role and checks that each is full" do
    code = McpMemory.fill()

    assert code =~ "Cachex.put(Ehos.Mcp.Views"
    assert code =~ "Cachex.put(Ehos.Mcp.Credentials"
    assert code =~ "{:ok, 1000} = Cachex.size(Ehos.Mcp.Views)"
    assert code =~ "{:ok, 5000} = Cachex.size(Ehos.Mcp.Credentials)"
    assert {:ok, _quoted} = Code.string_to_quoted(code)
  end

  test "sends as many requests at once as a pod serves, each with the most the bounds let in" do
    assert McpMemory.held() == %{
             requests: 8,
             waves: 10,
             body: 262_144,
             view: 262_144,
             answer: 262_144
           }
  end

  test "reads the anonymous memory of a cgroup v2 in MiB" do
    assert McpMemory.parse_anon("file 1\nanon 268435456\nkernel 2\n") == {:ok, 256}
    assert {:error, _no_anon} = McpMemory.parse_anon("cache 1\nrss 2\n")
  end

  # Docker as a measurement that ends finds it: the role's memory as `mock_stat/1` gives it, a
  # stub that started, a client that runs for two reads and answers every request.
  defp measured_docker do
    reads = :counters.new(2, [])

    fn
      "docker", ["network", "create", "--internal", _name] ->
        {"", 0}

      "docker", ["run" | _args] ->
        {"container\n", 0}

      "docker", ["exec", _name, "cat", "/sys/fs/cgroup/memory.peak"] ->
        {"#{352 * 1_048_576}\n", 0}

      "docker", ["exec", _name, "cat", "/sys/fs/cgroup/memory.stat"] ->
        :counters.add(reads, 1, 1)
        mock_stat(:counters.get(reads, 1))

      "docker", ["exec", _name, "timeout", "300", "/app/bin/ehos", "rpc", _code] ->
        {"", 0}

      "docker", ["logs", "--tail", "30", _name] ->
        {"", 0}

      "docker", ["logs", container] ->
        if String.ends_with?(container, "-stub"),
          do: {"ehos-mcp-memory: stub ready, view 262127 bytes\n", 0},
          else: {~s(ehos-mcp-memory: outcomes {"answered":80}\n), 0}

      "docker", ["inspect", "--format", "{{.State.Running}}", _client] ->
        :counters.add(reads, 2, 1)
        {if(:counters.get(reads, 2) < 3, do: "true\n", else: "false\n"), 0}

      "docker", [remove, _how, _object] when remove in ["rm", "network"] ->
        {"", 0}
    end
  end

  defp after_flag(args, flag), do: args |> Enum.drop_while(&(&1 != flag)) |> Enum.take(2)

  defp settings(args) do
    "EHOS_MCP=" <> settings = Enum.find(args, &String.starts_with?(&1, "EHOS_MCP="))
    JSON.decode!(settings)
  end

  # The first read finds no cgroup yet; the role then rises to 241 MiB and settles at 220 MiB;
  # the read after the caches are filled is the 151st, and the three under load the next.
  defp mock_stat(1), do: {"Error: cgroup not ready\n", 1}
  defp mock_stat(3), do: {"anon #{241 * 1_048_576}\n", 0}
  defp mock_stat(151), do: {"anon #{269 * 1_048_576}\n", 0}
  defp mock_stat(152), do: {"anon #{290 * 1_048_576}\n", 0}
  defp mock_stat(153), do: {"anon #{330 * 1_048_576}\n", 0}
  defp mock_stat(154), do: {"anon #{301 * 1_048_576}\n", 0}
  defp mock_stat(_read), do: {"anon #{220 * 1_048_576}\n", 0}
end

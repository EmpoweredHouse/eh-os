defmodule Ehos.Dev.OutsideDatabaseTest do
  # D-170: the stand-in for a cloud's PostgreSQL that `mix ehos.cluster outside-database` starts.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.OutsideDatabase

  doctest OutsideDatabase

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @network Jason.encode!([%{"IPAM" => %{"Config" => [%{"Subnet" => "172.18.0.0/16"}]}}])

  describe "start/1" do
    test "starts the server, lists it, waits for its check, sets its class",
         %{tmp_dir: dir} do
      calls = mock_programs_recording()

      assert {:ok, "The stand-in database outside is fit" <> _} = start(dir)

      assert [run] = for({"docker", ["run" | args]} <- calls.(), do: args)
      assert value_of(run, "--ip") == "172.18.255.245"
      assert value_of(run, "--network") == "k3d-ehos"
      # The superuser's password reaches the container from a file, never an argument.
      assert value_of(run, "--env-file") == Path.join(dir, "superuser.env")

      refute Enum.any?(
               run,
               &String.contains?(&1, File.read!(Path.join(dir, "superuser.password")))
             )

      assert [secret] =
               for({"kubectl", [_, _, "-n", "ehos-data", "create" | args]} <- calls.(), do: args)

      assert "--from-file=password=#{Path.join(dir, "manager.password")}" in secret

      refute Enum.any?(
               secret,
               &String.contains?(&1, File.read!(Path.join(dir, "manager.password")))
             )

      assert [upgrade] = for({"helm", args} <- calls.(), "upgrade" in args, do: args)
      assert "--reuse-values" in upgrade
      assert value_of(upgrade, "-f") == Path.join(dir, "values.json")

      assert %{"dataResources" => %{"external" => [entry]}} =
               OutsideDatabase.values(dir)

      assert %{
               "name" => "outside",
               "host" => "db.outside.test",
               "database" => "apps",
               "addressRanges" => ["172.18.255.240/28"],
               "managingRoleSecret" => "outside-manager",
               "administratorRole" => "dba"
             } = entry

      assert entry["ca"] == File.read!(Path.join(dir, "ca.crt"))

      assert [eval] = for({"kubectl", args} <- calls.(), "eval" in args, do: List.last(args))
      assert eval =~ "Ehos.Resources.classify(Ehos.Accounts.Scope.release()"
    end

    test "prepares the server as the guide says, with no right PUBLIC would take", %{tmp_dir: dir} do
      mock_programs_recording()
      assert {:ok, _message} = start(dir)

      # The server ran it; it holds the passwords in clear, so it is gone.
      refute File.exists?(Path.join([dir, "init", "init.sql"]))
      init = OutsideDatabase.init(dir)
      assert init =~ ~s(CREATE ROLE "ehos_manager" WITH LOGIN CREATEROLE NOCREATEDB)
      assert init =~ ~s(GRANT CREATE ON DATABASE "apps" TO "ehos_manager";)
      assert init =~ ~s(GRANT CONNECT ON DATABASE "apps" TO "ehos_manager" WITH GRANT OPTION;)
      assert init =~ ~s(REVOKE CONNECT, CREATE, TEMPORARY ON DATABASE "apps" FROM PUBLIC;)
    end

    test "starts no second server when one runs, and keeps its CA", %{tmp_dir: dir} do
      calls = mock_programs_recording(running: "true")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "server.crt"), "kept")
      kept_passwords(dir)
      File.write!(Path.join(dir, "ca.crt"), "the CA")

      assert {:ok, _message} = start(dir)
      refute Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
      refute Enum.any?(calls.(), &match?({"openssl", _}, &1))
      assert File.read!(Path.join(dir, "ca.crt")) == "the CA"
    end

    # Docker that cannot say removes nothing, the server's data included.
    test "removes and makes nothing when Docker cannot say whether the server is there", %{
      tmp_dir: dir
    } do
      calls = mock_programs_recording(running: :unknown)
      kept_passwords(dir)

      assert {:error, "`docker inspect` failed" <> _} = start(dir)
      refute Enum.any?(calls.(), &match?({"docker", [verb | _]} when verb in ["rm", "run"], &1))
    end

    # A later run then finds the passwords beside no server made with others.
    test "makes no password when Docker cannot say whether the server is there", %{
      tmp_dir: dir
    } do
      mock_programs_recording(running: :unknown)

      assert {:error, "`docker inspect` failed" <> _} = start(dir)
      refute File.exists?(Path.join(dir, "manager.password"))
    end

    test "deletes the init with its passwords when the server cannot be made", %{tmp_dir: dir} do
      calls =
        mock_programs_recording(run: {"docker: Error response from daemon: conflict\n", 125})

      assert {:error, "`docker` failed with exit status 125:" <> _} = start(dir)
      refute File.exists?(Path.join([dir, "init", "init.sql"]))

      # A container docker run made and could not start goes too: no later run starts it unready.
      assert [_before, _after_failure] =
               for({"docker", ["rm", "-f", "-v" | _]} <- calls.(), do: :removed)
    end

    test "deletes the init when the old server cannot be removed, and says it once", %{
      tmp_dir: dir
    } do
      mock_programs_recording(rm: {"Error response from daemon: device busy\n", 1})

      assert {:error,
              "`docker rm` failed with exit status 1:\nError response from daemon: device busy\n"} =
               start(dir)

      refute File.exists?(Path.join([dir, "init", "init.sql"]))
    end

    # A running server not made again keeps its passwords; new ones would sit beside it.
    test "deletes the passwords it made when the server is not made again", %{tmp_dir: dir} do
      mock_programs_recording(
        running: "true",
        rm: {"Error response from daemon: device busy\n", 1}
      )

      assert {:error, _message} = start(dir)
      refute File.exists?(Path.join(dir, "manager.password"))
    end

    # Its passwords come after every step that can stop, so a retry does not find them new.
    test "makes no password when the cluster's network cannot be read", %{tmp_dir: dir} do
      mock_programs_recording(network: {"Error: network not found\n", 1})

      assert {:error, _message} = start(dir)
      refute File.exists?(Path.join(dir, "manager.password"))
    end

    # Whatever stopped the run, its server is made again, never started with no init.
    test "makes the server again after a run that did not get it to take connections", %{
      tmp_dir: dir
    } do
      mock_programs_recording(run: {"docker: Error response from daemon: conflict\n", 125})
      kept_passwords(dir)
      assert {:error, _message} = start(dir)

      calls = mock_programs_recording(running: "false")

      assert {:ok, _message} = start(dir)
      refute {"docker", ["start", "ehos-outside-database"]} in calls.()
      assert Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
      refute File.exists?(Path.join(dir, "pending"))
    end

    # A run that stopped after a new password, before the server, leaves the mark.
    test "makes the server again when a run stopped after making a password", %{tmp_dir: dir} do
      kept_passwords(dir)
      File.rm!(Path.join(dir, "dba.password"))
      mock_programs_recording(running: "true")

      # The run stops right before the server is made.
      stop = fn
        {:step, "Starting PostgreSQL" <> _} -> raise "the machine stopped"
        _event -> :ok
      end

      assert_raise RuntimeError, fn ->
        OutsideDatabase.start(runner: CommandRunnerMock, dir: dir, attempts: 1, progress: stop)
      end

      assert File.exists?(Path.join(dir, "dba.password"))
      assert File.exists?(Path.join(dir, "pending"))

      calls = mock_programs_recording(running: "true")
      assert {:ok, _message} = start(dir)
      assert Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
      refute File.exists?(Path.join(dir, "pending"))
    end

    # A write that stopped part way leaves an empty file, which holds no password.
    test "makes a password again whose file is empty, and the server with it", %{tmp_dir: dir} do
      kept_passwords(dir)
      File.write!(Path.join(dir, "manager.password"), "")
      calls = mock_programs_recording(running: "true")

      assert {:ok, _message} = start(dir)
      assert File.read!(Path.join(dir, "manager.password")) != ""
      assert Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
      refute File.exists?(Path.join(dir, "manager.password.partial"))
    end

    test "starts a stopped server again, with its data", %{tmp_dir: dir} do
      calls = mock_programs_recording(running: "false")
      kept_passwords(dir)

      assert {:ok, _message} = start(dir)
      assert {"docker", ["start", "ehos-outside-database"]} in calls.()
      refute Enum.any?(calls.(), &match?({"docker", ["rm" | _]}, &1))
    end

    test "makes a running server again when its passwords are new", %{tmp_dir: dir} do
      calls = mock_programs_recording(running: "true")

      assert {:ok, _message} = start(dir)
      assert {"docker", ["rm", "-f", "-v", "ehos-outside-database"]} in calls.()
      assert Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
    end

    test "keeps each password and the CA's key from other users", %{tmp_dir: dir} do
      mock_programs_recording()
      assert {:ok, _message} = start(dir)

      for file <- [
            "superuser.password",
            "manager.password",
            "dba.password",
            "ca.key",
            "server.key"
          ] do
        assert Bitwise.band(File.stat!(Path.join(dir, file)).mode, 0o077) == 0, file
      end

      # The init and the copies in it are in a directory no other user may enter.
      assert Bitwise.band(File.stat!(dir).mode, 0o077) == 0
    end

    test "deletes the init with its passwords when the server does not take connections", %{
      tmp_dir: dir
    } do
      mock_programs_recording(isready: {"no response", 2})

      assert {:error, "ehos-outside-database did not take connections"} = start(dir)
      refute File.exists?(Path.join([dir, "init", "init.sql"]))
    end

    test "says what the check found when it does not pass", %{tmp_dir: dir} do
      mock_programs_recording(fit: "False")

      assert {:error, "The check of outside did not pass: `kubectl -n ehos-system get" <> _} =
               start(dir)
    end

    test "refuses before anything when there is no cluster", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: false)

      assert {:error, _message} = start(dir)
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end
  end

  describe "remove/1 and forget/1" do
    test "delete the container with its volume, and the directory", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "values.json"), "{}")

      expect(CommandRunnerMock, :run, fn "docker", ["rm", "-f", "-v", "ehos-outside-database"] ->
        {"", 0}
      end)

      assert OutsideDatabase.remove(CommandRunnerMock) == :ok
      assert OutsideDatabase.forget(dir) == :ok
      refute File.exists?(dir)
      assert OutsideDatabase.values(dir) == nil
    end

    test "a container that is not there is deleted already; another failure is said" do
      expect(CommandRunnerMock, :run, fn "docker", _args ->
        {"Error response from daemon: No such container: ehos-outside-database\n", 1}
      end)

      assert OutsideDatabase.remove(CommandRunnerMock) == :ok

      expect(CommandRunnerMock, :run, fn "docker", _args -> {"Cannot connect to Docker\n", 1} end)

      assert {:error, "`docker rm` failed with exit status 1:\nCannot connect" <> _} =
               OutsideDatabase.remove(CommandRunnerMock)
    end
  end

  describe "listed_values/2" do
    test "gives the entry while the container is there, and nothing once it is gone", %{
      tmp_dir: dir
    } do
      File.write!(Path.join(dir, "values.json"), ~s({"dataResources":{}}))
      expect(CommandRunnerMock, :run, fn "docker", ["inspect" | _] -> {"true\n", 0} end)

      assert OutsideDatabase.listed_values(CommandRunnerMock, dir) ==
               {:ok, %{"dataResources" => %{}}}

      expect(CommandRunnerMock, :run, fn "docker", ["inspect" | _] ->
        {"error: no such object: ehos-outside-database\n", 1}
      end)

      assert OutsideDatabase.listed_values(CommandRunnerMock, dir) == {:ok, nil}
    end

    # A deploy that took Docker's silence for absence would drop the entry.
    test "is an error when Docker cannot say", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "values.json"), ~s({"dataResources":{}}))

      expect(CommandRunnerMock, :run, fn "docker", ["inspect" | _] ->
        {"Cannot connect to the Docker daemon\n", 1}
      end)

      assert {:error, "`docker inspect` failed with exit status 1:\nCannot connect" <> _} =
               OutsideDatabase.listed_values(CommandRunnerMock, dir)
    end
  end

  defp kept_passwords(dir) do
    for name <- ["superuser.password", "manager.password", "dba.password"],
        do: File.write!(Path.join(dir, name), "kept")
  end

  defp start(dir),
    do: OutsideDatabase.start(runner: CommandRunnerMock, dir: dir, attempts: 1)

  defp value_of(args, flag), do: args |> Enum.drop_while(&(&1 != flag)) |> Enum.at(1)

  defp mock_programs_recording(opts \\ []) do
    {:ok, agent} = Agent.start_link(fn -> [] end)
    record = fn call -> Agent.update(agent, &[call | &1]) end

    stub(CommandRunnerMock, :run, fn program, args ->
      record.({program, args})
      answer(program, args, opts)
    end)

    fn -> agent |> Agent.get(& &1) |> Enum.reverse() end
  end

  defp answer("k3d", ["cluster", "list", "--output", "json"], opts),
    do: if(Keyword.get(opts, :exists, true), do: {~s([{"name": "ehos"}]), 0}, else: {"[]", 0})

  defp answer("k3d", ["cluster", "get", _name, "--output", "json"], _opts) do
    {Jason.encode!([
       %{
         "name" => "ehos",
         "nodes" => [
           %{
             "role" => "loadbalancer",
             "portMappings" => %{"443/tcp" => [%{"HostIp" => "", "HostPort" => "443"}]}
           }
         ]
       }
     ]), 0}
  end

  defp answer("kubectl", [_, _, "get", "nodes" | _], _opts), do: {"v1.37.1+k3s1", 0}

  # D-268: the cluster was made with the definition ehos_platform has now.
  defp answer("docker", ["inspect", "--format", "{{index .Config.Labels" <> _, _server], _opts),
    do: {"1\n", 0}

  defp answer("docker", ["run" | _], opts), do: Keyword.get(opts, :run, {"an id\n", 0})

  defp answer("docker", ["exec", _container, "pg_isready" | _], opts),
    do: Keyword.get(opts, :isready, {"accepting connections", 0})

  defp answer("docker", ["network", "inspect", _network], opts),
    do: Keyword.get(opts, :network, {@network, 0})

  defp answer("docker", ["rm" | _], opts), do: Keyword.get(opts, :rm, {"", 0})

  defp answer("docker", ["inspect" | _], opts) do
    case Keyword.get(opts, :running) do
      nil -> {"Error: No such object: ehos-outside-database\n", 1}
      :unknown -> {"Cannot connect to the Docker daemon\n", 1}
      state -> {state <> "\n", 0}
    end
  end

  defp answer("kubectl", [_, _, _, _, "get", "ehosresource" | _], opts),
    do: {Keyword.get(opts, :fit, "True"), 0}

  # openssl writes the file it is told to.
  defp answer("openssl", args, _opts) do
    case Enum.drop_while(args, &(&1 != "-out")) do
      ["-out", path | _] -> File.write!(path, "PEM of #{Path.basename(path)}")
      [] -> :ok
    end

    {"", 0}
  end

  defp answer(_program, _args, _opts), do: {"", 0}
end

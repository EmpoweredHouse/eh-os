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
    test "starts the server, lists it with the development flag, waits for its check, sets its class",
         %{tmp_dir: dir} do
      calls = mock_programs_recording()

      assert {:ok, "The database outside outside the installation is fit" <> _} = start(dir)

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

      assert %{"dataResources" => %{"externalUnderDevelopment" => true, "external" => [entry]}} =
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

      init = File.read!(Path.join([dir, "init", "init.sql"]))
      assert init =~ ~s(CREATE ROLE "ehos_manager" WITH LOGIN CREATEROLE NOCREATEDB)
      assert init =~ ~s(GRANT CREATE ON DATABASE "apps" TO "ehos_manager";)
      assert init =~ ~s(REVOKE CREATE, TEMPORARY ON DATABASE "apps" FROM PUBLIC;)
    end

    test "starts no second server when one runs, and keeps its CA", %{tmp_dir: dir} do
      calls = mock_programs_recording(running: true)
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "server.crt"), "kept")
      File.write!(Path.join(dir, "ca.crt"), "the CA")

      assert {:ok, _message} = start(dir)
      refute Enum.any?(calls.(), &match?({"docker", ["run" | _]}, &1))
      refute Enum.any?(calls.(), &match?({"openssl", _}, &1))
      assert File.read!(Path.join(dir, "ca.crt")) == "the CA"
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

  describe "remove/2" do
    test "deletes the container and the directory", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "values.json"), "{}")

      expect(CommandRunnerMock, :run, fn "docker", ["rm", "-f", "ehos-outside-database"] ->
        {"", 0}
      end)

      assert OutsideDatabase.remove(CommandRunnerMock, dir) == :ok
      refute File.exists?(dir)
      assert OutsideDatabase.values(dir) == nil
    end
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

  defp answer("k3d", ["cluster", "get", _name], opts),
    do: if(Keyword.get(opts, :exists, true), do: {"", 0}, else: {"not found", 1})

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
  defp answer("docker", ["network", "inspect", _network], _opts), do: {@network, 0}

  defp answer("docker", ["inspect" | _], opts),
    do: if(Keyword.get(opts, :running), do: {"true\n", 0}, else: {"", 1})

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

defmodule Ehos.Dev.TofuTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Tofu

  setup :verify_on_exit!

  @moduletag :tmp_dir

  test "finds each root module under deploy/tofu, the shared cloud-init document aside" do
    assert Tofu.root_modules("deploy/tofu") ==
             ["deploy/tofu/aws", "deploy/tofu/gcp", "deploy/tofu/oci"]
  end

  test "checks the formatting, then initialises and validates each module with the lock file read only",
       %{tmp_dir: tmp_dir} do
    test_pid = self()

    expect(CommandRunnerMock, :run, fn "tofu", args ->
      send(test_pid, {:fmt, args})
      {"", 0}
    end)

    modules = Tofu.root_modules("deploy/tofu")

    expect(CommandRunnerMock, :run_env, 2 * length(modules), fn "tofu", args, env ->
      send(test_pid, {:tofu, args, Map.new(env)})
      {"", 0}
    end)

    assert [{:ok, "tofu fmt", _} | validated] =
             Tofu.check(runner: CommandRunnerMock, build: tmp_dir)

    assert for({:ok, name, _} <- validated, do: name) ==
             Enum.map(modules, &"tofu validate #{&1}")

    assert_received {:fmt, ["fmt", "-check", "-recursive", "-diff", "-no-color", "deploy/tofu"]}
    assert_received {:tofu, ["-chdir=deploy/tofu/oci", "init" | init], env}
    assert "-backend=false" in init and "-lockfile=readonly" in init
    assert env["TF_PLUGIN_CACHE_DIR"] == Path.join(tmp_dir, "tofu-plugin-cache")
    assert String.starts_with?(env["TF_DATA_DIR"], tmp_dir)
    assert_received {:tofu, ["-chdir=deploy/tofu/oci", "validate", "-no-color"], _env}
  end

  test "says how to format and what validation found", %{tmp_dir: tmp_dir} do
    expect(CommandRunnerMock, :run, fn "tofu", _args -> {"main.tf\n", 3} end)

    modules = Tofu.root_modules("deploy/tofu")

    expect(CommandRunnerMock, :run_env, 2 * length(modules), fn
      "tofu", ["-chdir=" <> _, "init" | _], _env -> {"", 0}
      "tofu", ["-chdir=" <> _, "validate" | _], _env -> {"Error: Unsupported argument", 1}
    end)

    assert [{:error, "tofu fmt", fmt}, {:error, _name, validate} | _] =
             Tofu.check(runner: CommandRunnerMock, build: tmp_dir)

    assert fmt =~ "tofu fmt -recursive deploy/tofu"
    assert validate =~ "`tofu validate` exited with 1" and validate =~ "Unsupported argument"
  end

  test "says how to install OpenTofu when it is missing", %{tmp_dir: tmp_dir} do
    stub(CommandRunnerMock, :run, fn "tofu", _args -> {:error, :not_found} end)
    stub(CommandRunnerMock, :run_env, fn "tofu", _args, _env -> {:error, :not_found} end)

    for {:error, _name, message} <- Tofu.check(runner: CommandRunnerMock, build: tmp_dir) do
      assert message =~ "asdf install"
    end
  end

  # Every module installs the k3s the local cluster runs, with the same pinned install script: a
  # version bumped in one alone would install another k3s there, or fail its checksum at boot.
  test "every module pins the k3s of the local cluster, with one install script's checksum" do
    [_, local] = Regex.run(~r/image: rancher\/k3s:(v\S+)/, File.read!("deploy/k3d/ehos.yaml"))

    defaults =
      for module <- Tofu.root_modules("deploy/tofu") do
        variables = File.read!(Path.join(module, "variables.tf"))

        for name <- ["k3s_version", "k3s_install_sha256"] do
          case Regex.run(~r/variable "#{name}" \{.*?\n  default\s*=\s*"([^"]+)"/s, variables) do
            [_, value] -> value
            nil -> flunk("#{module}/variables.tf has no default for #{name}")
          end
        end
      end

    assert [[version, _sha256]] = Enum.uniq(defaults)
    assert String.replace(version, "+", "-") == local
  end
end

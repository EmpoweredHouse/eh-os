defmodule Ehos.Dev.TofuTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Tofu

  setup :verify_on_exit!

  @moduletag :tmp_dir

  test "finds each root module under deploy/tofu, the shared cloud-init document aside" do
    modules = Tofu.root_modules("deploy/tofu")
    assert "deploy/tofu/oci" in modules and "deploy/tofu/aws" in modules
    refute "deploy/tofu/cloud-init" in modules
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

    stub(CommandRunnerMock, :run_env, fn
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
end

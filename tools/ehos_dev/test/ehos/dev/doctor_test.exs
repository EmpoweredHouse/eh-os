defmodule Ehos.Dev.DoctorTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Doctor

  doctest Doctor

  setup :verify_on_exit!

  @tool_versions """
  erlang 28.5.0.11
  elixir 1.20.5-otp-28
  kubectl 1.36.4
  k3d 5.9.0
  helm 4.3.0
  kubeconform 0.8.0
  helm-docs 1.14.2
  opentofu 1.13.1
  nodejs 24.3.0
  """

  @runtime %{erlang: "28.5.0.11", elixir: "1.20.5"}

  @outputs %{
    "docker" => {"28.0.4\n", 0},
    "kubectl" => {"Client Version: v1.36.4\nKustomize Version: v5.8.1\n", 0},
    "k3d" => {"k3d version v5.9.0\nk3s version v1.35.5-k3s1 (default)\n", 0},
    "helm" => {"v4.3.0+gbec5b06\n", 0},
    "kubeconform" => {"v0.8.0\n", 0},
    "helm-docs" => {"helm-docs version 1.14.2\n", 0},
    # asdf's `opentofu` runs as `tofu`.
    "tofu" => {"OpenTofu v1.13.1\non darwin_arm64\n", 0},
    # asdf's `nodejs` runs as `node`.
    "node" => {"v24.3.0\n", 0}
  }

  describe "run/1 asks Docker" do
    test "for the server version, which fails when the daemon does not answer" do
      mock_programs_reporting_docker()

      run_doctor()

      assert_received {:docker_args, ["version", "--format", "{{.Server.Version}}"]}
    end
  end

  describe "run/1 on a ready machine" do
    test "passes every check, Docker first and then each pinned tool in file order" do
      mock_programs()

      checks = run_doctor()

      assert Enum.map(checks, &elem(&1, 1)) ==
               ~w(docker erlang elixir kubectl k3d helm kubeconform helm-docs opentofu nodejs)

      assert failures(checks) == []
    end
  end

  describe "run/1 and Docker" do
    test "tells the developer to install Docker when it is missing" do
      mock_programs(%{"docker" => {:error, :not_found}})

      assert failures(run_doctor()) == [
               {"docker",
                "Docker is not installed. Install Docker Desktop, OrbStack or Colima, " <>
                  "then run this again"}
             ]
    end

    test "tells the developer to start Docker when the daemon does not answer" do
      mock_programs(%{"docker" => {"Cannot connect to the Docker daemon", 1}})

      assert failures(run_doctor()) == [
               {"docker", "Docker is installed but not running. Start it, then run this again"}
             ]
    end
  end

  describe "run/1 and the runtime" do
    test "fails when another Erlang/OTP version runs than the pinned one" do
      mock_programs()

      assert failures(run_doctor(runtime: %{@runtime | erlang: "27.2"})) == [
               {"erlang",
                "erlang 28.5.0.11 is pinned but 27.2 runs. Run `asdf install` in this directory"}
             ]
    end

    test "compares Elixir without the -otp suffix asdf adds to the pin" do
      mock_programs()

      assert failures(run_doctor()) == []

      assert failures(run_doctor(runtime: %{@runtime | elixir: "1.19.6"})) == [
               {"elixir",
                "elixir 1.20.5-otp-28 is pinned but 1.19.6 runs. " <>
                  "Run `asdf install` in this directory"}
             ]
    end
  end

  describe "run/1 and external tools" do
    test "fails when a pinned tool is not installed" do
      mock_programs(%{"k3d" => {:error, :not_found}})

      assert failures(run_doctor()) == [
               {"k3d", "k3d 5.9.0 is not installed. Run `asdf install` in this directory"}
             ]
    end

    test "fails when another version of a tool runs" do
      mock_programs(%{"helm" => {"v3.22.0+g1234567\n", 0}})

      assert failures(run_doctor()) == [
               {"helm",
                "helm 4.3.0 is pinned but another version runs. " <>
                  "Run `asdf install` in this directory"}
             ]
    end

    test "does not accept a longer version that starts with the pinned one" do
      mock_programs(%{"kubectl" => {"Client Version: v1.36.40\n", 0}})

      assert failures(run_doctor()) == [
               {"kubectl",
                "kubectl 1.36.4 is pinned but another version runs. " <>
                  "Run `asdf install` in this directory"}
             ]
    end

    test "reports a tool that exits with an error instead of its version" do
      mock_programs(%{"helm" => {"segmentation fault\n", 139}})

      assert failures(run_doctor()) == [
               {"helm", "helm 4.3.0 did not report its version: segmentation fault"}
             ]
    end

    test "reports a pinned tool it does not know how to check" do
      mock_programs()

      checks = run_doctor(tool_versions: @tool_versions <> "terraform 1.9.0\n")

      assert failures(checks) == [
               {"terraform",
                "`terraform` is pinned in .tool-versions but the doctor cannot check it"}
             ]
    end
  end

  describe "parse_tool_versions/1" do
    test "ignores comments and lines without a version" do
      contents = "erlang 28.5 # trailing comment\nnodejs\n  \n# only a comment\nhelm 4.3.0\n"

      assert Doctor.parse_tool_versions(contents) == [{"erlang", "28.5"}, {"helm", "4.3.0"}]
    end
  end

  defp mock_programs(overrides \\ %{}) do
    outputs = Map.merge(@outputs, overrides)
    stub(CommandRunnerMock, :run, fn program, _args -> Map.fetch!(outputs, program) end)
  end

  defp mock_programs_reporting_docker do
    test_pid = self()

    stub(CommandRunnerMock, :run, fn
      "docker", args ->
        send(test_pid, {:docker_args, args})
        {"28.0.4\n", 0}

      program, _args ->
        Map.fetch!(@outputs, program)
    end)
  end

  defp run_doctor(opts \\ []) do
    Doctor.run(
      Keyword.merge(
        [runner: CommandRunnerMock, tool_versions: @tool_versions, runtime: @runtime],
        opts
      )
    )
  end

  defp failures(checks), do: for({:error, name, message} <- checks, do: {name, message})
end

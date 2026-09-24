defmodule Ehos.Dev.ClusterTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.CommandRunnerMock

  doctest Cluster

  setup :verify_on_exit!

  @digest "sha256:" <> String.duplicate("ab", 32)

  describe "deploy/k3d/ehos.yaml" do
    test "reads the name, the ingress port and the registry the cluster is created with" do
      cluster = Cluster.read_config()

      assert cluster == %Cluster{
               name: "ehos",
               http_port: 8080,
               registry: "k3d-ehos-registry.localhost",
               registry_port: 5111
             }

      assert Cluster.url(cluster) == "http://ehos.localhost:8080"
      assert Cluster.context(cluster) == "k3d-ehos"
      assert Cluster.host() == "ehos.localhost"
    end

    test "pins the k3s image to the Kubernetes version the chart is validated against" do
      config = YamlElixir.read_from_string!(File.read!("deploy/k3d/ehos.yaml"))

      assert config["image"] == "rancher/k3s:v1.36.4-k3s1"
    end
  end

  describe "parse_config/1 on a mistaken file" do
    @valid """
    metadata: {name: ehos}
    ports: [{port: "8080:80", nodeFilters: [loadbalancer]}]
    registries: {create: {name: reg, hostPort: "5111"}}
    """

    test "accepts a port written as a number" do
      config = String.replace(@valid, ~s("5111"), "5111")

      assert %Cluster{registry_port: 5111} = Cluster.parse_config(config)
    end

    test "names the field that is wrong" do
      for {from, to, field} <- [
            {~s("8080:80"), ~s("8080:443"), "`ports`"},
            {~s("5111"), ~s("fifty"), "`registries.create.hostPort`"},
            {"name: ehos", "name: ''", "`metadata.name`"}
          ] do
        error =
          assert_raise ArgumentError, fn ->
            Cluster.parse_config(String.replace(@valid, from, to))
          end

        assert error.message =~ "deploy/k3d/ehos.yaml: " <> field
      end
    end
  end

  describe "up/1 on a machine without the cluster" do
    test "creates it, installs CloudNativePG, then builds, pushes and installs EHOS" do
      calls = record_calls(exists: false)

      assert {:ok, message} = up()
      assert message == "EHOS is running at http://ehos.localhost:8080 (image #{@digest})"

      assert [
               {"k3d", ["cluster", "get", "ehos"]},
               {"k3d", ["cluster", "create", "--config", "deploy/k3d/ehos.yaml"]},
               {"helm", ["upgrade", "--install", "cnpg", "cloudnative-pg" | cnpg]},
               {"k3d", ["cluster", "get", "ehos"]},
               {"docker", ["build", "--tag", "localhost:5111/ehos:dev", "."]},
               {"docker", ["push", "localhost:5111/ehos:dev"]},
               {"helm", ["package", "deploy/charts/ehos", "--destination", _dir]},
               {"helm", ["upgrade", "--install", "ehos", "/tmp/x/ehos-0.1.0.tgz" | ehos]}
             ] = calls.()

      assert ["--repo", "https://cloudnative-pg.github.io/charts", "--version", "0.29.1" | _] =
               cnpg

      assert "--wait" in cnpg
      assert context_of(cnpg) == "k3d-ehos"

      assert "--wait" in ehos
      assert context_of(ehos) == "k3d-ehos"
      assert value_of(ehos, "--namespace") == "ehos-system"
      assert "image.repository=k3d-ehos-registry.localhost:5111/ehos" in ehos
      assert "image.digest=#{@digest}" in ehos
      assert "governance.host=ehos.localhost" in ehos
      assert "governance.url.scheme=http" in ehos
      assert "governance.url.port=8080" in ehos
    end

    test "refuses to start when a port the cluster needs is taken, and says which" do
      record_calls(exists: false)

      assert {:error, message} = up(port_free?: &(&1 != 8080))
      assert message =~ "Port 8080 is in use"
    end

    test "stops at the first step that fails, with its output" do
      calls = record_calls(exists: false, fail: {"helm", "upgrade"})

      assert {:error, message} = up()
      assert message =~ "`helm` failed with exit status 1"
      assert message =~ "boom"
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end
  end

  describe "up/1 on a machine with the cluster" do
    test "keeps it, without checking its ports" do
      calls = record_calls(exists: true)

      assert {:ok, _message} = up(port_free?: fn _port -> flunk("checked a port") end)
      refute Enum.any?(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1))
    end
  end

  describe "deploy/1" do
    test "refuses before building when there is no cluster" do
      calls = record_calls(exists: false)

      assert {:error, "There is no cluster ehos. Run `mix ehos.cluster up`"} =
               Cluster.deploy(runner: CommandRunnerMock)

      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "fails when docker push reports no digest" do
      record_calls(exists: true, push_output: "pushed\n")

      assert {:error, message} = Cluster.deploy(runner: CommandRunnerMock)
      assert message =~ "did not report a digest"
    end

    test "says how to find a missing tool" do
      stub(CommandRunnerMock, :run, fn
        "k3d", _args -> {"", 0}
        _program, _args -> {:error, :not_found}
      end)

      assert {:error, "`docker` is not installed. Run `mix ehos.doctor` to see what is missing"} =
               Cluster.deploy(runner: CommandRunnerMock)
    end
  end

  describe "down/1" do
    test "deletes the cluster and the registry created with it" do
      expect(CommandRunnerMock, :run, fn "k3d",
                                         ["cluster", "delete", "--config", "deploy/k3d/ehos.yaml"] ->
        {"", 0}
      end)

      assert {:ok, "The cluster ehos and its registry are deleted"} =
               Cluster.down(runner: CommandRunnerMock)
    end
  end

  describe "status/1" do
    test "shows EHOS's pods in the cluster's own context" do
      CommandRunnerMock
      |> expect(:run, fn "k3d", ["cluster", "get", "ehos"] -> {"", 0} end)
      |> expect(:run, fn "kubectl", args ->
        assert args == ["--context", "k3d-ehos", "get", "pods", "-n", "ehos-system"]
        {"ehos-governance-1   1/1   Running\n", 0}
      end)

      assert {:ok, "http://ehos.localhost:8080\nehos-governance-1   1/1   Running\n"} =
               Cluster.status(runner: CommandRunnerMock)
    end

    test "says how to create the cluster when there is none" do
      expect(CommandRunnerMock, :run, fn "k3d", ["cluster", "get", "ehos"] -> {"not found", 1} end)

      assert {:ok, "There is no cluster ehos. Run `mix ehos.cluster up`"} =
               Cluster.status(runner: CommandRunnerMock)
    end
  end

  describe "port_free?/1" do
    test "is false while something listens on the port, and true once it stops" do
      {:ok, socket} = :gen_tcp.listen(0, ip: {0, 0, 0, 0})
      {:ok, port} = :inet.port(socket)

      refute Cluster.port_free?(port)

      :ok = :gen_tcp.close(socket)
      assert Cluster.port_free?(port)
    end
  end

  defp up(opts \\ []) do
    Cluster.up(Keyword.merge([runner: CommandRunnerMock, port_free?: fn _port -> true end], opts))
  end

  # Stubs every program with success and returns a function listing the calls made, in order.
  #
  #   * `:exists` — whether `k3d cluster get` finds the cluster, until `k3d cluster create` runs;
  #   * `:fail` — `{program, first argument}` of a call that fails with "boom";
  #   * `:push_output` — what `docker push` prints (by default, a digest).
  defp record_calls(opts) do
    {:ok, agent} = Agent.start_link(fn -> %{calls: [], exists: opts[:exists]} end)
    fail = Keyword.get(opts, :fail)
    push_output = Keyword.get(opts, :push_output, "dev: digest: #{@digest} size: 856\n")

    stub(CommandRunnerMock, :run, fn program, args ->
      state = Agent.get_and_update(agent, &{&1, %{&1 | calls: [{program, args} | &1.calls]}})

      cond do
        fail == {program, hd(args)} ->
          {"boom\n", 1}

        match?({"k3d", ["cluster", "create" | _]}, {program, args}) ->
          Agent.update(agent, &%{&1 | exists: true})
          {"", 0}

        true ->
          answer(program, args, state.exists, push_output)
      end
    end)

    fn -> agent |> Agent.get(& &1.calls) |> Enum.reverse() end
  end

  defp answer("k3d", ["cluster", "get" | _], exists?, _push),
    do: if(exists?, do: {"", 0}, else: {"not found", 1})

  defp answer("docker", ["push" | _], _exists?, push_output), do: {push_output, 0}

  defp answer("helm", ["package" | _], _exists?, _push),
    do: {"Successfully packaged chart and saved it to: /tmp/x/ehos-0.1.0.tgz\n", 0}

  defp answer(_program, _args, _exists?, _push), do: {"", 0}

  defp context_of(args), do: value_of(args, "--kube-context")

  defp value_of(args, flag) do
    args |> Enum.drop_while(&(&1 != flag)) |> Enum.at(1)
  end
end

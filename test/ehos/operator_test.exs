defmodule Ehos.OperatorTest do
  use ExUnit.Case, async: true

  @moduletag evidence: "D-26"

  # The manager is connected through the Kubernetes client itself.
  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  @kubeconfig """
  apiVersion: v1
  kind: Config
  clusters:
    - name: local
      cluster:
        server: https://127.0.0.1:6443
  users:
    - name: developer
      user:
        token: not-a-real-token
  contexts:
    - name: local
      context:
        cluster: local
        user: developer
  current-context: local
  """

  test "the operator tree starts on its own, without the governance plane's processes" do
    pid = start_supervised!({Ehos.Operator, []})

    assert Process.alive?(pid)
    assert Supervisor.which_children(pid) == []
  end

  test "the leader-election lease lives in ehos-system, where the operator's Role applies" do
    # Verified against a k3s cluster: without this, bonny puts the lease in `default`.
    assert Bonny.Config.namespace() == Ehos.Cluster.namespace()
    assert Bonny.Config.name() == "ehos-operator"
  end

  describe "the operator's processes" do
    @describetag :tmp_dir

    test "starts no manager when told not to" do
      assert Ehos.Operator.children(manager: false) == []
    end

    test "starts the manager connected through a kubeconfig, watching ehos-system", %{
      tmp_dir: dir
    } do
      path = kubeconfig(dir)

      # D-173: the periodic passes' supervisor starts before the manager that hands them to it.
      assert [
               {Ehos.Operator.Taken, []},
               {Task.Supervisor, [name: Ehos.Operator.Passes, max_children: 20]},
               {Ehos.Operator.Nats.Floors, []},
               {Ehos.Operator.Manager, opts}
             ] = Ehos.Operator.children(conn: {:kubeconfig, path, "local"})

      assert %K8s.Conn{url: "https://127.0.0.1:6443"} = opts[:conn]
      assert opts[:watch_namespace] == Ehos.Cluster.namespace()
    end

    test "watches the namespace it is configured with", %{tmp_dir: dir} do
      config = [conn: {:kubeconfig, kubeconfig(dir), "local"}, watch_namespace: "elsewhere"]

      assert [_taken, _passes, _floors, {Ehos.Operator.Manager, opts}] =
               Ehos.Operator.children(config)

      assert opts[:watch_namespace] == "elsewhere"
    end

    # D-206: an installation that runs events has the operator hold NATS's keys and connection.
    test "holds NATS too when the installation runs events", %{tmp_dir: dir} do
      nats = Ehos.NatsSettings.settings()

      config = [conn: {:kubeconfig, kubeconfig(dir), "local"}, nats: nats]

      assert [
               _taken,
               _passes,
               _floors,
               {Ehos.Operator.Manager, manager},
               {Ehos.Operator.Nats, opts}
             ] =
               Ehos.Operator.children(config)

      assert opts == [conn: manager[:conn], settings: nats, namespace: Ehos.Cluster.namespace()]
    end

    # D-238: where logs are collected, it says how many lines the collectors dropped.
    test "reads the log collectors' drops when the environments' settings name a collector", %{
      tmp_dir: dir
    } do
      collector = %{
        "namespace" => "ehos-system",
        "podLabels" => %{"app.kubernetes.io/component" => "telemetry-collector"},
        "collectorPodLabels" => %{"ehos.empowered.house/log-collector" => "true"}
      }

      config = [
        conn: {:kubeconfig, kubeconfig(dir), "local"},
        environment: %{telemetry: collector}
      ]

      assert [
               _taken,
               _passes,
               _floors,
               {Ehos.Operator.Manager, manager},
               {Ehos.Operator.CollectorLosses, opts}
             ] = Ehos.Operator.children(config)

      assert opts == [conn: manager[:conn], collector: collector]

      assert [_taken, _passes, _floors, {Ehos.Operator.Manager, _manager}] =
               Ehos.Operator.children(Keyword.put(config, :environment, %{telemetry: nil}))
    end

    test "refuses to start, naming the kubeconfig, when it cannot connect", %{tmp_dir: dir} do
      path = Path.join(dir, "missing")

      assert_raise RuntimeError,
                   ~r/cannot connect to Kubernetes through .*missing, context local/,
                   fn ->
                     Ehos.Operator.children(conn: {:kubeconfig, path, "local"})
                   end
    end

    # D-55: runtime.exs records why the chart's settings were refused, and only starting the manager
    # fails on it, so bin/migrate in the operator role still gives its own refusal.
    test "refuses to start the manager, saying why, when its settings for environments were refused" do
      assert_raise RuntimeError,
                   "cannot start the operator: the operator's environment lacks EHOS_NAMESPACE_ROLE",
                   fn ->
                     Ehos.Operator.children(
                       conn: :service_account,
                       environment_error: "the operator's environment lacks EHOS_NAMESPACE_ROLE"
                     )
                   end

      assert Ehos.Operator.children(manager: false, environment_error: "ignored") == []
    end

    test "refuses to start the manager, saying why, when where NATS is was refused" do
      assert_raise RuntimeError, "cannot start the operator: EHOS_NATS_URL must be tls://", fn ->
        Ehos.Operator.children(conn: :service_account, nats_error: "EHOS_NATS_URL must be tls://")
      end
    end

    test "refuses to start outside a cluster when told to use the pod's service account" do
      assert_raise RuntimeError, ~r/through the pod's service account/, fn ->
        Ehos.Operator.children(conn: :service_account)
      end
    end
  end

  defp kubeconfig(dir) do
    path = Path.join(dir, "kubeconfig")
    File.write!(path, @kubeconfig)
    path
  end
end

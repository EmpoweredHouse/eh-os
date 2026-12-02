defmodule Ehos.Cluster.NatsTest do
  # D-206 (#1931): the chart's NATS server runs in operator mode with the keys the operator made on
  # its first start, answers the operator over TLS checked against the NATS CA, and is reached by
  # no workload and not by the governance plane. The keys are the operator's, never Helm's, so
  # neither an upgrade nor an uninstall touches them.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Keys, Nkey}

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(6)

  @server "ehos-nats.ehos-system.svc.cluster.local"

  setup_all do
    environment = "cluster-test-nats-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{environment}"
    dir = Path.join(System.tmp_dir!(), "ehos-nats-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{managed}'s ehos-default-deny was not made", 90, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    # The server starts once the operator has written its configuration.
    kubectl!(["-n", namespace(), "rollout", "status", "statefulset/ehos-nats", "--timeout=180s"])

    %{managed: managed}
  end

  # Through a port forwarded to the server's pod, which no network rule sees, with the operator's
  # keys and the CA's copy, read as the operator reads them: a user of the system account asks the
  # server for its connections, over TLS checked by the server's name. The running operator's own
  # connection is among them. A second VM in the operator's container would pass its memory limit.
  test "the server answers the operator over TLS, with the keys the operator made" do
    {:ok, keys} = Keys.from_secret(secret!("ehos-nats-keys"))

    [{:Certificate, ca, :not_encrypted}] =
      kubectl_stdout!(["-n", namespace(), "get", "configmap", "ehos-nats-ca", "-o", "json"])
      |> Jason.decode!()
      |> get_in(["data", "ca.crt"])
      |> :public_key.pem_decode()

    {:ok, _apps} = Application.ensure_all_started(:gnat)
    operator_ip = pod_ip!(namespace(), "app.kubernetes.io/component=operator")

    connections =
      with_port_forward(namespace(), "pod/ehos-nats-0", 4222, fn port ->
        settings =
          Ehos.NatsSettings.settings(%{host: @server, port: port})
          |> Nats.connection_settings(ca, Keys.operator_user(keys, DateTime.utc_now()))
          |> Map.merge(%{host: "127.0.0.1", name: "cluster-test"})

        {:ok, gnat} = Gnat.start_link(settings)

        # The operator may still wait to try again when the server becomes ready: up to a minute.
        connections = until_operator(gnat, 30)

        Gnat.stop(gnat)
        connections
      end)

    operator = Enum.filter(connections, &(&1["name"] == "ehos-operator"))

    assert [_ | _] = operator, "the operator is not connected: #{inspect(connections)}"
    assert Enum.all?(operator, &(&1["ip"] == operator_ip)), inspect(operator)
    assert Enum.all?(operator, &(&1["tls_version"] in ["1.2", "1.3"])), inspect(operator)
  end

  defp until_operator(gnat, attempts) do
    listed = connections(gnat)

    if attempts == 1 or Enum.any?(listed, &(&1["name"] == "ehos-operator")) do
      listed
    else
      Process.sleep(2_000)
      until_operator(gnat, attempts - 1)
    end
  end

  defp connections(gnat) do
    {:ok, %{body: body}} =
      Gnat.request(gnat, "$SYS.REQ.SERVER.PING.CONNZ", "", receive_timeout: 5_000)

    body |> Jason.decode!() |> get_in(["data", "connections"])
  end

  test "an application's pod in an environment cannot reach it, by its name or its address", %{
    managed: managed,
    tmp_dir: dir
  } do
    labels = %{"ehos.empowered.house/application" => "nats#{System.unique_integer([:positive])}"}

    for target <- [@server, pod_ip!(namespace(), "app.kubernetes.io/component=nats")] do
      assert probe(managed, target, 4222, dir, labels,
               as: replicaset_controller(),
               until_blocked: true
             ) =~ "blocked",
             target
    end
  end

  # The NATS CA certifies only the server: a certificate of it elsewhere would be one the operator,
  # and later the bus proxies, trust as the server.
  test "nobody but the server's Certificate in ehos-system is issued from the NATS CA", %{
    tmp_dir: dir
  } do
    issuer = %{"name" => "ehos-nats", "kind" => "ClusterIssuer"}

    for {ns, name} <- [{"default", "ehos-nats"}, {namespace(), "cluster-test-nats"}] do
      certificate = %{
        "apiVersion" => "cert-manager.io/v1",
        "kind" => "Certificate",
        "metadata" => %{"name" => name},
        "spec" => %{"secretName" => "x", "dnsNames" => [@server], "issuerRef" => issuer}
      }

      {output, _status} =
        kubectl(["-n", ns, "create", "--dry-run=server", "-f", write!(certificate, dir)])

      assert output =~ "ehos-nats-ca", "#{ns}/#{name} was admitted: #{output}"
    end
  end

  # Its own rule refuses it: a pod in `default` has no rule of its own on what it reaches.
  test "a pod in another namespace cannot reach it", %{tmp_dir: dir} do
    assert probe("default", @server, 4222, dir, %{}, until_blocked: true) =~ "blocked"
  end

  test "the governance plane cannot reach it" do
    output =
      kubectl_stdout!(
        [
          "--namespace",
          namespace(),
          "exec",
          "deploy/ehos-governance",
          "--container",
          "governance"
        ] ++
          [
            "--",
            "bash",
            "-c",
            "if timeout 3 bash -c '< /dev/tcp/#{@server}/4222'; then echo reached; else echo blocked; fi"
          ]
      )

    assert last_line(output) == "blocked"
  end

  # An upgrade renders the chart again and an uninstall deletes what it rendered: neither reaches
  # an object Helm never rendered. The server's configuration was written for these keys.
  test "the keys are the operator's, not Helm's, and the server's configuration is theirs" do
    keys = secret!("ehos-nats-keys")
    config = secret!("ehos-nats-config")

    assert keys["metadata"]["labels"]["app.kubernetes.io/managed-by"] == "ehos-operator"
    refute Map.has_key?(keys["metadata"]["annotations"] || %{}, "meta.helm.sh/release-name")

    refute helm!(["get", "manifest", "ehos"]) =~ "name: ehos-nats-keys"

    {:ok, seed} = Base.decode64(keys["data"]["operator.seed"])

    assert config["metadata"]["annotations"]["ehos.empowered.house/nats-operator"] ==
             Nkey.public_key(seed)
  end

  defp secret!(name),
    do:
      kubectl_stdout!(["-n", namespace(), "get", "secret", name, "-o", "json"]) |> Jason.decode!()

  defp helm!(args) do
    {output, 0} =
      System.cmd(
        "helm",
        args ++
          ["--namespace", namespace(), "--kube-context", Cluster.context(cluster())]
      )

    output
  end
end

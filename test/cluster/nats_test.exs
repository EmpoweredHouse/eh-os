defmodule Ehos.Cluster.NatsTest do
  # D-206 (#1931): the chart's NATS server runs in operator mode with the keys the operator made on
  # its first start, answers the operator over TLS checked against the NATS CA, and is reached by
  # no workload and not by the governance plane. The keys are the operator's, never Helm's, so
  # neither an upgrade nor an uninstall touches them.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster
  alias Ehos.Operator.Nats.Nkey

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(6)

  @server "ehos-nats.ehos-system.svc.cluster.local"

  # Run in the operator's container with `bin/ehos eval`, as the operator: it reads the keys and the
  # server's CA through its service account, connects as a user of the system account it issues
  # itself, and prints the name of the server that answers the system account's ping.
  @answers """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  user = Ehos.Operator.Nats.Keys.operator_user(keys, DateTime.utc_now())
  {:ok, gnat} = Gnat.start_link(Ehos.Operator.Nats.connection_settings(settings, ca, user))
  {:ok, %{body: body}} = Gnat.request(gnat, "$SYS.REQ.SERVER.PING", "", receive_timeout: 5_000)
  %{"server" => %{"name" => name}} = Jason.decode!(body)
  IO.puts("NATS_SERVER " <> name)
  """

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

  test "the server answers the operator over TLS, with the keys the operator made" do
    output =
      kubectl_stdout!(
        ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"] ++
          ["--", "/app/bin/ehos", "eval", @answers]
      )

    assert last_line(output) == "NATS_SERVER ehos-nats-0"
  end

  test "an application's pod in an environment cannot reach it, by its name or its address", %{
    managed: managed,
    tmp_dir: dir
  } do
    labels = %{"ehos.empowered.house/application" => "nats#{System.unique_integer([:positive])}"}

    for target <- [@server, pod_ip!(namespace(), "app.kubernetes.io/component=nats")] do
      assert probe(managed, target, 4222, dir, labels, as: replicaset_controller()) =~ "blocked",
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
    assert probe("default", @server, 4222, dir) =~ "blocked"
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

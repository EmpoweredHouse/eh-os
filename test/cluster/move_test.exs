defmodule Ehos.Cluster.MoveTest do
  # D-158 (#1301): an installation that runs under its own CA moves to public certificates at
  # another host, through the installer's own move (`EhosPlatform.Move`), against Pebble, Let's
  # Encrypt's test server, and acme-dns in the cluster (`Ehos.ClusterAcme`).
  #
  # First a move to a host whose records the company never made: its console certificate is never
  # issued, the move stops after its wait, and the console still answers at ehos.localhost under
  # the installation's CA. Then a move to ehos-moved.localhost, whose records Unbound holds: the
  # console answers there under Pebble's chain, the installation's CA is gone, a credential EHOS
  # issued before the move is refused, and the person signs in again with their password.
  #
  # Like public_certificates_test.exs, it runs after every other cluster test, in the Cluster job's
  # step `mix test --only public_certificates`, and puts the cluster back when it ends: the CA's
  # Secret, kept from before the move, so the CA every other test trusts is the same one; the
  # release's revision; CoreDNS's rule for ehos.localhost.
  #
  # A run stopped before it ends (Ctrl-C) leaves the cluster moved, the installation's CA deleted:
  # `kubectl apply --server-side -f` the CA's Secret it saved first in $TMPDIR/ehos-move-<n>/,
  # delete the namespaces ehos-move-test and ehos-acme-dns, then `mix ehos.cluster deploy`.
  #
  # Not `use Ehos.ClusterCase`, which tags the module `:cluster`. Nothing here prints a password, a
  # credential or a cookie: a failure message can reach CI's log.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase
  import Ehos.ClusterBrowser, only: [keep: 3, csrf!: 2]

  alias Ehos.ClusterAcme
  alias Ehos.Dev.Cluster
  alias EhosPlatform.Install
  alias EhosPlatform.Move
  alias EhosPlatform.PublicCertificates

  @moduletag :public_certificates
  @moduletag evidence: "D-158"
  @moduletag timeout: :timer.minutes(40)

  @namespace "ehos-move-test"
  @acme_dns_namespace "ehos-acme-dns"
  @cert_manager "cert-manager"
  @old "ehos.localhost"
  @new "ehos-moved.localhost"
  @unissued "ehos-unissued.localhost"
  @local_ca "ehos-local-ca"
  @console_tls "ehos-governance-tls"
  @public_tls "ehos-governance-public-tls"
  @console_issuer "ehos-acme-console"
  @addresses_issuer "ehos-acme-addresses"
  # cert-manager v1.21.2's, which the chart's policy holds the solver's pod to.
  @solver "quay.io/jetstack/cert-manager-acmesolver@sha256:699b40d622211ab7accad8a21b04c5fbaa1841ef7a12621e8de492dbe27b2503"
  @script "test/support/cluster/move.exs"
  @marker "MOVE"
  # How long the move that cannot succeed waits for the console's certificate.
  @unissued_wait_ms 90_000

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-move-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    # It holds the CA's key while the module puts it back.
    File.chmod!(dir, 0o700)
    revision = release_revision()
    authority = write!(ca_secret!(), dir)

    on_exit(fn -> restore(revision, authority, dir) end)

    # A run soon after another finds its namespaces still going.
    for namespace <- [@namespace, @acme_dns_namespace] do
      case kubectl(["wait", "--for=delete", "namespace/#{namespace}", "--timeout=3m"]) do
        {_output, 0} -> :ok
        {output, _status} -> flunk("#{namespace} from an earlier run is still going:\n#{output}")
      end
    end

    # A person with a password, and a credential EHOS issued them at ehos.localhost.
    person = governance_eval!(@script, @marker, run: System.system_time(:millisecond))
    before = api(@old, person["credential"], ca_file())

    kubectl!(["create", "namespace", @namespace])
    pebble_ca = ClusterAcme.listener_certificate!(@namespace, dir)
    moved = installer(@new)

    :ok = PublicCertificates.pull_credential(moved, nil)
    {:ok, challenge} = PublicCertificates.acme_dns(moved)
    :ok = PublicCertificates.account_keys(moved)
    ips = ClusterAcme.services!(@namespace, dir)
    ClusterAcme.unbound!(@namespace, ips, %{@new => challenge}, dir)
    ClusterAcme.pebble!(@namespace, ips, dir)
    root = ClusterAcme.root!(@namespace, dir)
    ClusterAcme.coredns!("ehos-move-test", [@new, @unissued], ips)
    root_file = Path.join(dir, "pebble-root.pem")

    unissued = move_never_issued(pebble_ca, root_file, dir)

    # acme-dns answers for one host at a time: for the new one again, with the account it holds.
    {:ok, ^challenge} = PublicCertificates.acme_dns(moved)
    values = public_values(@new, pebble_ca, root_file)
    rendered = render!(values, dir)
    :ok = Move.issuers(moved, rendered)
    {:ok, _accounts} = PublicCertificates.issuers(moved, fn -> {:ok, rendered} end)

    assert {:ok, _waiting} =
             Move.run(moved,
               render: fn -> {:ok, rendered} end,
               chart: fn -> upgrade(values) end,
               # Addresses earlier cluster tests left are not this test's to wait for.
               addresses_timeout: 30_000
             )

    # The Secret ready, the kubelet updates the pod's copy within its sync period, and the server
    # reads it within a minute (EhosWeb.TLSCertificate); the new pods are ready already.
    await("the console did not answer at #{@new} under Pebble's chain", 300, fn ->
      match?({:ok, _certificate}, ClusterAcme.handshake(@new, root))
    end)

    %{person: person, before: before, unissued: unissued, root: root, root_file: root_file}
  end

  describe "a move whose console certificate is never issued" do
    test "stops after its wait, and the console still answers at its old host under its own CA",
         %{unissued: unissued} do
      assert {:error, "Let's Encrypt did not issue the certificate of the console for " <> _} =
               unissued.result

      assert unissued.host == @old
      assert unissued.console_issuer == @local_ca
      assert {:ok, _certificate} = unissued.handshake
      assert unissued.installers_certificate == ""
    end
  end

  describe "a move to public certificates at another host" do
    test "serves the console at the new host under Pebble's chain, and removes the installation's CA",
         %{root: root} do
      assert {:ok, _certificate} = ClusterAcme.handshake(@new, root)
      assert {:error, {:tls_alert, {:unknown_ca, _}}} = ClusterAcme.handshake(@new, ca_file())
      assert secret_issuer("ehos-system", @public_tls) == @console_issuer

      for {kind, namespace} <- [
            {"clusterissuer/#{@local_ca}", nil},
            {"validatingadmissionpolicy/#{@local_ca}", nil},
            {"secret/#{@local_ca}", @cert_manager},
            {"secret/#{@console_tls}", "ehos-system"}
          ] do
        on = if namespace, do: ["-n", namespace], else: []

        assert kubectl(["get", kind, "--ignore-not-found", "-o", "name" | on]) == {"", 0},
               "#{kind} is still there"
      end
    end

    test "refuses a credential issued before it, and signs the person in again at the new host",
         %{person: person, before: before, root_file: root_file} do
      assert before == 200
      assert api(@new, person["credential"], root_file) == 401
      assert settings_after_sign_in(@new, person["email"], person["password"], root_file) == 200
    end
  end

  # A move to a host whose records nobody made, with the issuers and their policy for it, stopped
  # after its wait; what the cluster serves then.
  defp move_never_issued(pebble_ca, root_file, dir) do
    target = installer(@unissued)
    {:ok, _challenge} = PublicCertificates.acme_dns(target)
    rendered = render!(public_values(@unissued, pebble_ca, root_file), dir)
    :ok = Move.issuers(target, rendered)
    {:ok, _accounts} = PublicCertificates.issuers(target, fn -> {:ok, rendered} end)

    result =
      Move.run(target,
        render: fn -> {:ok, rendered} end,
        chart: fn -> {:error, "the chart was installed for #{@unissued}"} end,
        certificate_timeout: @unissued_wait_ms
      )

    %{
      result: result,
      host: release_host(),
      console_issuer: secret_issuer("ehos-system", @console_tls),
      handshake: ClusterAcme.handshake(@old, ca_file()),
      installers_certificate:
        kubectl_stdout!([
          "-n",
          "ehos-system",
          "get",
          "certificate",
          @public_tls,
          "--ignore-not-found",
          "-o",
          "name"
        ])
        |> last_line()
    }
  end

  # The installer as it runs against this cluster, for `host`.
  defp installer(host) do
    %Install{
      context: context(),
      host: host,
      source: EhosPlatform.Source.checkout(File.cwd!()),
      runner: EhosPlatform.CommandRunnerImpl
    }
  end

  defp context, do: Cluster.context(cluster())

  # What the installer gives the chart for public certificates at `host`, against Pebble and with
  # Pebble's root as what workloads trust, over the values the release has.
  defp public_values(host, pebble_ca, root_file) do
    PublicCertificates.chart_values(
      server: ClusterAcme.directory(@namespace),
      ca_bundle: pebble_ca,
      solver_image: @solver
    ) ++
      [
        "--set",
        "governance.host=#{host}",
        "--set",
        "governance.ingress.tls.secretName=#{@public_tls}",
        "--set",
        "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@console_issuer}",
        "--set",
        "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@addresses_issuer}",
        "--set-file",
        "environments.caCertificate=#{root_file}"
      ]
  end

  defp render!(values, dir) do
    reused = Path.join(dir, "values-#{System.unique_integer([:positive])}.json")
    {json, 0} = helm(["get", "values", "ehos", "-o", "json"], stderr: false)
    File.write!(reused, json)

    {output, status} =
      helm(["template", "ehos", "deploy/charts/ehos", "-f", reused] ++ values, stderr: true)

    assert status == 0, "helm template exited #{status}:\n#{output}"
    output
  end

  defp upgrade(values) do
    case helm(
           [
             "upgrade",
             "ehos",
             "deploy/charts/ehos",
             "--reuse-values",
             "--wait",
             "--timeout",
             "10m"
           ] ++
             values,
           stderr: true
         ) do
      {_output, 0} -> :ok
      {output, status} -> {:error, "helm upgrade exited #{status}:\n#{output}"}
    end
  end

  # stdout alone where JSON is read: a warning of helm's on stderr would not parse.
  defp helm(args, stderr: stderr?) do
    System.cmd("helm", ["--kube-context", context(), "-n", namespace() | args],
      stderr_to_stdout: stderr?
    )
  end

  defp release_revision do
    {json, 0} = helm(["status", "ehos", "-o", "json"], stderr: false)
    json |> Jason.decode!() |> Map.fetch!("version")
  end

  defp release_host do
    {json, 0} = helm(["get", "values", "ehos", "-o", "json"], stderr: false)
    json |> Jason.decode!() |> get_in(["governance", "host"])
  end

  # The installation's CA, its key with it, as the cluster holds it before the move: put back when
  # the module ends, so every other test, and a developer's trust, keep the same CA.
  defp ca_secret! do
    @cert_manager
    |> then(&kubectl_stdout!(["-n", &1, "get", "secret", @local_ca, "-o", "json"]))
    |> Jason.decode!()
    |> then(fn secret ->
      # cert-manager's annotations with it, so the CA's Certificate finds it current and issues
      # nothing again; not its owner, which the move deleted.
      metadata =
        secret["metadata"]
        |> Map.take(["name", "namespace", "labels", "annotations"])
        |> Map.update(
          "annotations",
          %{},
          &Map.delete(&1, "kubectl.kubernetes.io/last-applied-configuration")
        )

      secret |> Map.take(["apiVersion", "kind", "type", "data"]) |> Map.put("metadata", metadata)
    end)
  end

  # Every step runs, whichever fails, and the module fails after them with what did, so the cluster
  # is never left moved unsaid.
  defp restore(revision, authority_file, dir) do
    old = installer(@old)

    steps = [
      # Server-side, so no annotation keeps a copy of the CA's key.
      {"the CA's Secret put back",
       kubectl(["apply", "--server-side", "--force-conflicts", "-f", authority_file])},
      {"the installation's CA for #{@old}", result(Install.certificate_authority(old))},
      # As the move does: the workloads the rollback rolls out reach EHOS at the old host.
      {"CoreDNS's rule for #{@old}", result(Install.name_in_cluster(old))},
      {"helm rollback to revision #{revision}",
       helm(
         ["rollback", "ehos", to_string(revision), "--wait", "--timeout", "10m"],
         stderr: true
       )},
      {"CoreDNS's server block removed",
       kubectl([
         "-n",
         "kube-system",
         "patch",
         "configmap",
         "coredns-custom",
         "--type=merge",
         "-p",
         ~S({"data":{"ehos-move-test.server":null}})
       ])},
      {"CoreDNS restarted",
       kubectl(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])},
      {"CoreDNS rolled out",
       kubectl(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])},
      {"the accounts' Secrets removed",
       kubectl([
         "-n",
         @cert_manager,
         "delete",
         "secret",
         "ehos-acme-console",
         "ehos-acme-addresses",
         "ehos-acme-dns",
         "--ignore-not-found"
       ])},
      {"the ACME issuers and their policy removed",
       kubectl([
         "delete",
         "clusterissuer/#{@console_issuer}",
         "clusterissuer/#{@addresses_issuer}",
         "validatingadmissionpolicybinding/ehos-acme-issuers",
         "validatingadmissionpolicy/ehos-acme-issuers",
         "--ignore-not-found"
       ])},
      {"the console's public certificate removed",
       kubectl([
         "-n",
         "ehos-system",
         "delete",
         "certificate/#{@public_tls}",
         "secret/#{@public_tls}",
         "--ignore-not-found"
       ])},
      {"#{@namespace} removed", kubectl(["delete", "namespace", @namespace, "--wait=false"])},
      {"#{@acme_dns_namespace} removed",
       kubectl(["delete", "namespace", @acme_dns_namespace, "--wait=false"])}
    ]

    failed = for {what, {output, status}} <- steps, status != 0, do: "#{what}:\n#{output}"

    # The saved CA's Secret is the only copy of its key outside the cluster: kept until it is back.
    failed = failed ++ kept_unless_back(steps, dir, authority_file)

    assert failed == [], "the cluster was not restored:\n" <> Enum.join(failed, "\n")

    await("the console did not answer at #{@old} under the installation's CA again", 300, fn ->
      secret_issuer("ehos-system", @console_tls) == @local_ca and
        match?({:ok, _certificate}, ClusterAcme.handshake(@old, ca_file()))
    end)
  end

  defp kept_unless_back([{_put_back, {_output, 0}} | _rest], dir, _file) do
    File.rm_rf!(dir)
    []
  end

  defp kept_unless_back(_steps, _dir, file), do: ["the CA's Secret is kept in #{file}"]

  defp result(:ok), do: {"", 0}
  defp result({:error, message}), do: {message, 1}

  defp secret_issuer(namespace, name) do
    case kubectl([
           "-n",
           namespace,
           "get",
           "secret",
           name,
           "-o",
           ~S'jsonpath={.metadata.annotations.cert-manager\.io/issuer-name}'
         ]) do
      {issuer, 0} -> issuer
      _missing -> nil
    end
  end

  # What EHOS's API answers `credential` at `host`: the status of `GET /api/v1`, which any person
  # who may open the console may read.
  defp api(host, credential, cacertfile) do
    case at(host, "/api/v1", cacertfile,
           headers: [{"authorization", "Bearer " <> credential}, {"accept", "application/json"}]
         ) do
      {:ok, %Req.Response{status: status}} -> status
      {:error, exception} -> flunk("GET /api/v1 at #{host}: #{inspect(exception.__struct__)}")
    end
  end

  # The person signs in at `host` with their password, as the log-in page's form does: what their
  # settings page then answers, 200 rather than a redirect to log in. Its status alone, so a
  # failed assertion prints neither the password nor the credential.
  defp settings_after_sign_in(host, email, password, cacertfile) do
    {:ok, page} = at(host, "/people/log-in", cacertfile, [])
    assert page.status == 200, "the log-in page at #{host} answered #{page.status}"
    jar = keep(%{}, host, page)

    {:ok, logged_in} =
      at(host, "/people/log-in", cacertfile,
        jar: jar,
        method: :post,
        headers: [{"content-type", "application/x-www-form-urlencoded"}],
        body:
          URI.encode_query([
            {"_csrf_token", csrf!(page, "the log-in page at #{host}")},
            {"person[email]", email},
            {"person[password]", password}
          ])
      )

    assert logged_in.status == 302, "logging in at #{host} answered #{logged_in.status}"
    jar = keep(jar, host, logged_in)
    {:ok, settings} = at(host, "/people/settings", cacertfile, jar: jar)
    settings.status
  end

  # A request to `host` through the cluster's ingress, verified against `cacertfile`, with the
  # jar's cookies for `host`, never following a redirect or retrying.
  defp at(host, path, cacertfile, opts) do
    {jar, opts} = Keyword.pop(opts, :jar, %{})

    cookies =
      jar |> Map.get(host, %{}) |> Enum.map_join("; ", fn {name, value} -> "#{name}=#{value}" end)

    headers = if cookies == "", do: [], else: [{"cookie", cookies}]

    Req.request(
      [
        url: "https://127.0.0.1:#{cluster().https_port}#{path}",
        headers: [{"host", host} | headers] ++ Keyword.get(opts, :headers, []),
        connect_options: [hostname: host, transport_opts: [cacertfile: cacertfile]],
        redirect: false,
        retry: false,
        receive_timeout: 20_000
      ] ++ Keyword.drop(opts, [:headers])
    )
  end
end

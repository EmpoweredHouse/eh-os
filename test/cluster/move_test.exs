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
  # release's revision; CoreDNS's rule for ehos.localhost. The person it signs in is the same one
  # each run, `moved@move.test`, since EHOS never deletes a person: a developer's cluster keeps one.
  #
  # A run stopped before it ends (Ctrl-C) leaves the cluster moved, the installation's CA deleted:
  # `kubectl apply --server-side -f` the CA's Secret it saved first in $TMPDIR/ehos-move-<n>/,
  # delete the namespaces ehos-move-test and ehos-acme-dns, then `mix ehos.cluster deploy`.
  #
  # Not `use Ehos.ClusterCase`, which tags the module `:cluster`. Nothing here prints a password, a
  # credential or a cookie: a failure message can reach CI's log.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase
  import Ehos.ClusterBrowser, only: [at: 3, csrf!: 2, keep: 3, post_form: 5]

  alias Ehos.ClusterAcme
  alias Ehos.ClusterRelease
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
  @script "test/support/cluster/move.exs"
  @marker "MOVE"
  # How long the move that cannot succeed waits for the console's certificate.
  @unissued_wait_ms 90_000

  setup_all do
    ClusterAcme.assert_restore_time!()
    dir = Path.join(System.tmp_dir!(), "ehos-move-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    # It holds the CA's key while the module puts it back.
    File.chmod!(dir, 0o700)
    revision = ClusterRelease.revision()
    authority = write!(ca_secret!(), dir)

    on_exit(fn -> restore(revision, authority, dir) end)

    ClusterAcme.await_gone!([@namespace, @acme_dns_namespace])

    # A person with a password, and a credential EHOS issued them at ehos.localhost.
    person = governance_eval!(@script, @marker, [])
    before = api(@old, person["credential"], ca_file())

    kubectl!(["create", "namespace", @namespace])
    pebble_ca = ClusterAcme.listener_certificate!(@namespace, dir)
    moved = ClusterAcme.installer(@new)

    :ok = PublicCertificates.pull_credential(moved, nil)
    {:ok, challenge} = PublicCertificates.acme_dns(moved)
    :ok = PublicCertificates.account_keys(moved)
    ips = ClusterAcme.services!(@namespace, dir)
    ClusterAcme.unbound!(@namespace, ips, %{@new => challenge}, dir)
    ClusterAcme.pebble!(@namespace, ips, dir)
    root = ClusterAcme.root!(@namespace, dir)
    ClusterAcme.coredns!("ehos-move-test", [@new, @unissued], ips)
    root_file = ClusterAcme.root_file(dir)

    unissued = move_never_issued(pebble_ca, dir)

    # acme-dns answers for one host at a time: for the new one again, with the account it holds.
    {:ok, ^challenge} = PublicCertificates.acme_dns(moved)
    values = public_values(@new, pebble_ca, dir)
    rendered = ClusterRelease.render!(values, dir)
    :ok = Move.issuers(moved, rendered)
    {:ok, _accounts} = PublicCertificates.issuers(moved, fn -> {:ok, rendered} end)
    await_admitted(@new, dir)

    assert {:ok, _waiting} =
             Move.run(moved,
               render: fn -> {:ok, rendered} end,
               chart: fn -> ClusterRelease.upgrade(values) end,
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
      assert ClusterAcme.secret_issuer("ehos-system", @public_tls) == @console_issuer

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
  defp move_never_issued(pebble_ca, dir) do
    target = ClusterAcme.installer(@unissued)
    {:ok, _challenge} = PublicCertificates.acme_dns(target)
    rendered = ClusterRelease.render!(public_values(@unissued, pebble_ca, dir), dir)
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
      host: get_in(ClusterRelease.values(), ["governance", "host"]),
      console_issuer: ClusterAcme.secret_issuer("ehos-system", @console_tls),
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

  # #1384: the API server takes up a changed admission policy a moment after it is written, and
  # the move asks for the console's certificate at once, its records being made already. The move
  # to ehos-unissued.localhost left ehos-acme-issuers admitting that host alone, so until the
  # policy for `host` was in force, the move's certificate could be refused. EhosPlatform.Move
  # does not wait for it either; this test waits, so what it shows is the move once its policy is
  # in force.
  defp await_admitted(host, dir) do
    certificate = %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "Certificate",
      "metadata" => %{"name" => "ehos-move-test-admitted"},
      "spec" => %{
        "secretName" => "ehos-move-test-admitted",
        "dnsNames" => [host],
        "issuerRef" => %{"kind" => "ClusterIssuer", "name" => @console_issuer}
      }
    }

    path = write!(certificate, dir)
    create = ["-n", "ehos-system", "create", "--dry-run=server", "-f", path]

    await("ehos-acme-issuers did not admit the console's certificate for #{host}", 60, fn ->
      match?({_output, 0}, kubectl(create))
    end)
  end

  # What the installer gives the chart for public certificates at `host`, against Pebble, over the
  # values the release has: the console's certificate in a Secret of its own.
  defp public_values(host, pebble_ca, dir) do
    ClusterAcme.chart_values(@namespace, pebble_ca, dir) ++
      [
        "--set",
        "governance.host=#{host}",
        "--set",
        "governance.ingress.tls.secretName=#{@public_tls}"
      ]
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
    old = ClusterAcme.installer(@old)

    steps =
      [
        # Server-side, so no annotation keeps a copy of the CA's key.
        {"the CA's Secret put back",
         kubectl(["apply", "--server-side", "--force-conflicts", "-f", authority_file])},
        {"the installation's CA for #{@old}", result(Install.certificate_authority(old))},
        # As the move does: the workloads the rollback rolls out reach EHOS at the old host.
        {"CoreDNS's rule for #{@old}", result(Install.name_in_cluster(old))},
        {"helm rollback to revision #{revision}", ClusterRelease.rollback(revision)}
      ] ++
        ClusterAcme.coredns_removed("ehos-move-test") ++
        [
          {"the console's public certificate removed",
           kubectl([
             "-n",
             "ehos-system",
             "delete",
             "certificate/#{@public_tls}",
             "secret/#{@public_tls}",
             "--ignore-not-found"
           ])}
        ] ++
        ClusterAcme.accounts_removed(@namespace, [
          "validatingadmissionpolicybinding/ehos-acme-issuers",
          "validatingadmissionpolicy/ehos-acme-issuers"
        ])

    # The saved CA's Secret is the only copy of its key outside the cluster: kept until it is back.
    ClusterAcme.assert_restored!(
      ClusterAcme.failures(steps) ++ kept_unless_back(steps, dir, authority_file)
    )

    await("the console did not answer at #{@old} under the installation's CA again", 300, fn ->
      ClusterAcme.secret_issuer("ehos-system", @console_tls) == @local_ca and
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

  # What EHOS's API answers `credential` at `host`: the status of `GET /api/v1`, which any person
  # who may open the console may read.
  defp api(host, credential, cacertfile) do
    case at(host, "/api/v1",
           cacertfile: cacertfile,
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
    {:ok, page} = at(host, "/people/log-in", cacertfile: cacertfile)
    assert page.status == 200, "the log-in page at #{host} answered #{page.status}"

    {jar, logged_in} =
      post_form(
        keep(%{}, host, page),
        host,
        "/people/log-in",
        [
          {"_csrf_token", csrf!(page, "the log-in page at #{host}")},
          {"person[email]", email},
          {"person[password]", password}
        ],
        cacertfile: cacertfile
      )

    assert logged_in.status == 302, "logging in at #{host} answered #{logged_in.status}"
    {:ok, settings} = at(host, "/people/settings", cacertfile: cacertfile, jar: jar)
    settings.status
  end
end

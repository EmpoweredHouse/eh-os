defmodule Ehos.Cluster.PublicCertificatesTest do
  # D-158, D-155 (#1195): an installation with public certificates, against Pebble, Let's Encrypt's
  # test server, and acme-dns, in the cluster. The console's certificate is issued by DNS-01
  # through acme-dns, an address's by HTTP-01 through Traefik, each from an account of its own;
  # a workload verifies EHOS with Pebble's root alone; the console's certificate is renewed while
  # the governance plane keeps running; and admission holds each account to its names.
  #
  # The cluster runs the installation's own CA for every other cluster test, so this module is
  # excluded from `mix test --only cluster` and runs after it, in a step of its own:
  # `mix test --only public_certificates`. It upgrades the release with public certificates, and
  # rolls it back to the revision it found when it ends.
  #
  # Unbound stands in for the company's DNS and the resolver Let's Encrypt asks: it holds the
  # company's records for ehos.localhost as a zone and follows the CNAME into acme-dns's, which a
  # stub zone sends to acme-dns. CoreDNS sends the two names its own rule leaves out to Unbound,
  # as a server's resolver would send them to the internet. Pebble does not check CAA records.
  #
  # acme-dns's project publishes its image for amd64 alone, as the Cluster job's runner is; on an
  # arm64 machine the cluster needs emulation for it.
  #
  # Not `use Ehos.ClusterCase`, which tags the module `:cluster`: `--only cluster` runs a test whose
  # tag has any value, `cluster: false` included. Its helpers are imported alone.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase

  alias Ehos.Dev.Cluster

  @moduletag :public_certificates
  @moduletag evidence: "D-158"
  @moduletag timeout: :timer.minutes(25)

  @namespace "ehos-acme-test"
  @addresses "ehos-addresses"
  @cert_manager "system:serviceaccount:cert-manager:cert-manager"
  @host "ehos.localhost"
  @console_tls "ehos-governance-tls"
  @console_issuer "ehos-acme-console"
  @addresses_issuer "ehos-acme-addresses"
  # The admission policies of EHOS's chart that hold the two accounts and the solver.
  @policies ~r/ValidatingAdmissionPolicy '(ehos-acme-issuers|ehos-acme-solver|ehos-addresses-writers)'/
  @solver_policy ~r/ValidatingAdmissionPolicy 'ehos-acme-solver'/

  @pebble "ghcr.io/letsencrypt/pebble:2.10.1@sha256:ddf230642b1a584f519f32e347de1b05a6e4c1f6c35c1863b33effeab5f78199"
  @acme_dns "joohoi/acme-dns:v2.0.2@sha256:8d327df58b1c9f6361c76734f9761a108fa4f12cf7ca94440a0404a28f75de62"
  # Unbound 1.26.2, by the digest of its index of 21 October 2026.
  @unbound "klutchell/unbound@sha256:50cbeb32b5838a829a7226b19cb151f9535bd7f9f3190f950780f452fe807478"
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"
  # cert-manager v1.21.2's, which the chart's policy holds the solver's pod to.
  @solver "quay.io/jetstack/cert-manager-acmesolver@sha256:699b40d622211ab7accad8a21b04c5fbaa1841ef7a12621e8de492dbe27b2503"

  @pebble_host "pebble.#{@namespace}.svc.cluster.local"
  @acme_dns_api "http://acme-dns.#{@namespace}.svc.cluster.local:8080"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-acme-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    revision = release_revision()

    on_exit(fn -> restore(revision, dir) end)

    # A run soon after another finds its namespace still going.
    case kubectl(["wait", "--for=delete", "namespace/#{@namespace}", "--timeout=3m"]) do
      {_output, 0} -> :ok
      {output, _status} -> flunk("#{@namespace} from an earlier run is still going:\n#{output}")
    end

    kubectl!(["create", "namespace", @namespace])
    pebble_ca = pebble_listener_certificate!(dir)
    ips = services!(dir)
    acme_dns!(dir)
    account = register!()
    accounts!(account, dir)
    unbound!(ips, account, dir)
    pebble!(ips, dir)
    root = pebble_root!(dir)
    coredns!(ips)
    upgrade!(pebble_ca, root, dir)

    await("the console's certificate was not issued by #{@console_issuer}", 300, fn ->
      console_issuer() == @console_issuer and console_ready?()
    end)

    # The Secret ready, the kubelet updates the pod's copy within its sync period, and the server
    # reads it within a minute (EhosWeb.TLSCertificate).
    await("the console did not serve the certificate from #{@console_issuer}", 300, fn ->
      match?({:ok, _certificate}, handshake(root))
    end)

    %{root: root, dir: dir}
  end

  describe "the console" do
    test "is served under Pebble's chain, which the local CA's trust does not verify", %{
      root: root
    } do
      assert {:ok, _certificate} = handshake(root)
      assert {:error, {:tls_alert, {:unknown_ca, _}}} = handshake(ca_file())
    end

    test "is verified by a workload with the roots the installation gives it, Pebble's alone", %{
      dir: dir
    } do
      name = "public-certs-#{System.unique_integer([:positive])}"
      kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])
      on_exit(fn -> kubectl(["-n", namespace(), "delete", "ehosenvironment", name]) end)

      # trust-manager copies environments.caCertificate into the environment's namespace.
      given =
        await("the environment was not given ehos-ca", 120, fn ->
          case kubectl(["-n", "ehos-env-#{name}", "get", "configmap", "ehos-ca", "-o", "json"]) do
            {json, 0} -> json |> Jason.decode!() |> get_in(["data", "ca.crt"])
            _missing -> nil
          end
        end)

      # trust-manager writes the certificates again, so they are compared, not their PEM text.
      assert ders(given) == ders(File.read!(Path.join(dir, "pebble-root.pem")))

      # An environment's namespace runs only the installation's images, so the workload runs
      # beside it with the same ConfigMap, as tls_test.exs does.
      probe_ns = "ehos-acme-probe-#{System.unique_integer([:positive])}"
      kubectl!(["create", "namespace", probe_ns])
      on_exit(fn -> kubectl(["delete", "namespace", probe_ns, "--wait=false"]) end)
      configmap!(probe_ns, "ehos-ca", %{"ca.crt" => given})

      assert {0, _output} =
               curl(probe_ns, "with-roots", @host, [
                 "--cacert",
                 "/etc/ehos/ca.crt",
                 "https://#{@host}/.well-known/jwks.json"
               ])

      # curl's exit status 60: the peer's certificate could not be verified.
      assert {60, _output} =
               curl(probe_ns, "without-roots", @host, ["https://#{@host}/.well-known/jwks.json"])
    end

    # The Secret deleted, cert-manager orders again from Pebble by DNS-01; the kubelet updates the
    # pod's copy within its sync period, and the server reads it within a minute
    # (EhosWeb.TLSCertificate).
    test "is renewed without the governance plane restarting", %{root: root} do
      {:ok, before} = handshake(root)
      pods = governance_pods()

      kubectl!(["-n", namespace(), "delete", "secret", @console_tls])

      await("the renewed certificate was not served", 300, fn ->
        match?({:ok, served} when served != before, handshake(root))
      end)

      assert console_issuer() == @console_issuer
      assert governance_pods() == pods
    end
  end

  describe "an application's address" do
    # An address as the operator writes it, made here by the cluster's administrator, whom the
    # policy on ehos-addresses does not bind: its ExternalName names the governance plane, which
    # Traefik may reach, and answers its plain listener's redirect.
    test "is issued its certificate by HTTP-01 and served under Pebble's chain", %{
      root: root,
      dir: dir
    } do
      name = "probe-#{System.unique_integer([:positive])}"
      host = "#{name}.pebble.#{@host}"
      kubectl!(["-n", @addresses, "apply", "-f", write!(address_service(name), dir)])
      kubectl!(["-n", @addresses, "apply", "-f", write!(address_ingress(name, host), dir)])

      on_exit(fn ->
        kubectl(["-n", @addresses, "delete", "ingress,service", name, "--ignore-not-found"])
      end)

      await("the address's certificate was not issued", 300, fn ->
        kubectl([
          "-n",
          @addresses,
          "get",
          "certificate",
          "ehos-tls-#{name}",
          "-o",
          ~S'jsonpath={.status.conditions[?(@.type=="Ready")].status}'
        ]) == {"True", 0}
      end)

      assert secret_issuer(@addresses, "ehos-tls-#{name}") == @addresses_issuer

      probe_ns = "ehos-acme-probe-#{System.unique_integer([:positive])}"
      kubectl!(["create", "namespace", probe_ns])
      on_exit(fn -> kubectl(["delete", "namespace", probe_ns, "--wait=false"]) end)
      configmap!(probe_ns, "ehos-ca", %{"ca.crt" => root})

      assert {0, output} =
               curl(probe_ns, "address", host, [
                 "--cacert",
                 "/etc/ehos/ca.crt",
                 "--output",
                 "/dev/null",
                 "--write-out",
                 "%{ssl_verify_result}",
                 "https://#{host}/"
               ])

      assert output =~ ~r/^0$/m
    end
  end

  describe "admission (D-158, D-155)" do
    test "admits each account for its own names and namespace", %{dir: dir} do
      assert admitted?(admin(), namespace(), certificate(@console_issuer, [@host]), dir)

      assert admitted?(
               admin(),
               @addresses,
               certificate(@addresses_issuer, ["ledger.production.#{@host}"]),
               dir
             )
    end

    test "refuses the console's account outside ehos-system or for another name", %{dir: dir} do
      assert refused?(@addresses, certificate(@console_issuer, [@host]), dir)
      assert refused?("default", certificate(@console_issuer, [@host]), dir)
      assert refused?(namespace(), certificate(@console_issuer, ["other.#{@host}"]), dir)
      assert refused?(namespace(), certificate(@console_issuer, [@host, "evil.example"]), dir)
    end

    test "refuses the addresses' account outside ehos-addresses, for the console's host, another form or a wildcard",
         %{dir: dir} do
      for names <- [
            [@host],
            ["edge.#{@host}"],
            ["a.b.c.#{@host}"],
            ["*.production.#{@host}"],
            ["ledger.production.#{@host}", "evil.example"]
          ] do
        assert refused?(@addresses, certificate(@addresses_issuer, names), dir), inspect(names)
      end

      assert refused?(
               namespace(),
               certificate(@addresses_issuer, ["ledger.production.#{@host}"]),
               dir
             )
    end

    test "refuses a CA, an address, a URI or a client certificate from either account", %{
      dir: dir
    } do
      name = "ledger.production.#{@host}"

      for changes <- [
            %{"isCA" => true},
            %{"ipAddresses" => ["10.0.0.1"]},
            %{"uris" => ["spiffe://ehos/ledger"]},
            %{"usages" => ["client auth"]}
          ] do
        assert refused?(@addresses, certificate(@addresses_issuer, [name], changes), dir),
               inspect(changes)
      end
    end

    test "refuses a request to either account from anyone but cert-manager, and a signing request",
         %{dir: dir} do
      assert refused?(@addresses, certificate_request(@addresses_issuer, dir), dir)
      assert refused?(namespace(), certificate_request(@console_issuer, dir), dir)

      for issuer <- [@console_issuer, @addresses_issuer] do
        assert refused?(
                 nil,
                 signing_request("clusterissuers.cert-manager.io/#{issuer}", dir),
                 dir
               )
      end
    end

    # cert-manager acts on an Order whoever makes it, and would order from the account.
    test "refuses an ACME order for either account from anyone but cert-manager, or elsewhere",
         %{dir: dir} do
      assert refused?(@addresses, order(@addresses_issuer, dir), dir)

      # cert-manager would use the account whatever group the Order names. Admission policies run
      # before cert-manager's webhook, so the refusal is the policy's.
      foreign = put_in(order(@console_issuer, dir), ["spec", "issuerRef", "group"], "x.example")
      assert refused?("default", foreign, dir)
      assert refused?(namespace(), order(@console_issuer, dir), dir)
      assert refused_as?(@cert_manager, "default", order(@addresses_issuer, dir), dir)
      assert refused_as?(@cert_manager, @addresses, order(@console_issuer, dir), dir)
      assert admitted?(@cert_manager, @addresses, order(@addresses_issuer, dir), dir)
    end

    # The console's request, which cert-manager made when it issued it: only cert-manager adds or
    # removes its finalizers or owners, and anyone may leave them as they are.
    test "refuses an administrator a finalizer on a request to the console's account" do
      request =
        kubectl!([
          "-n",
          namespace(),
          "get",
          "certificaterequests",
          "-o",
          ~S'jsonpath={.items[?(@.spec.issuerRef.name=="ehos-acme-console")].metadata.name}'
        ])
        |> String.split()
        |> List.first() || flunk("cert-manager made no request to #{@console_issuer}")

      patch = fn changes ->
        kubectl([
          "-n",
          namespace(),
          "patch",
          "certificaterequest",
          request,
          "--type=merge",
          "-p",
          Jason.encode!(%{"metadata" => changes}),
          "--dry-run=server"
        ])
      end

      assert {output, status} = patch.(%{"finalizers" => ["example.com/held"]})
      assert status != 0 and output =~ @policies, output

      assert {_output, 0} = patch.(%{"annotations" => %{"example.com/note" => "x"}})
    end

    test "admits cert-manager's solver in ehos-addresses", %{dir: dir} do
      for object <- [solver_pod(), solver_service(), solver_ingress("ledger.production.#{@host}")] do
        assert admitted?(@cert_manager, @addresses, object, dir), object["kind"]
      end
    end

    test "refuses a solver pod with another image, a volume or a token", %{dir: dir} do
      for pod <- [
            put_in(solver_pod(), ["spec", "containers", Access.at(0), "image"], @curl),
            put_in(solver_pod(), ["spec", "volumes"], [%{"name" => "x", "emptyDir" => %{}}]),
            put_in(solver_pod(), ["spec", "automountServiceAccountToken"], true)
          ] do
        assert refused_as?(@cert_manager, @addresses, pod, dir, @solver_policy)
      end
    end

    test "refuses a solver Service that is not ClusterIP, has an external address, or another port or none",
         %{dir: dir} do
      for service <- [
            put_in(solver_service(), ["spec", "type"], "NodePort"),
            put_in(solver_service(), ["spec", "externalIPs"], ["192.0.2.10"]),
            put_in(solver_service(), ["spec", "ports"], [%{"name" => "x", "port" => 53}]),
            solver_service()
            |> put_in(["spec", "clusterIP"], "None")
            |> put_in(["spec", "ports"], [])
          ] do
        assert refused_as?(@cert_manager, @addresses, service, dir, @solver_policy),
               inspect(service["spec"])
      end
    end

    # cert-manager may delete any Service or Ingress by its roles; here only its solvers.
    test "refuses cert-manager the deletion of an address", %{dir: dir} do
      name = "keep-#{System.unique_integer([:positive])}"
      kubectl!(["-n", @addresses, "apply", "-f", write!(address_service(name), dir)])

      on_exit(fn ->
        kubectl(["-n", @addresses, "delete", "service", name, "--ignore-not-found"])
      end)

      {output, status} =
        kubectl([
          "--as",
          @cert_manager,
          "-n",
          @addresses,
          "delete",
          "service",
          name,
          "--dry-run=server"
        ])

      assert status != 0
      assert output =~ @solver_policy
    end

    test "refuses a solver Ingress for another host, a wildcard, with TLS, another path or annotation",
         %{dir: dir} do
      good = "ledger.production.#{@host}"

      for ingress <- [
            solver_ingress(@host),
            solver_ingress("edge.#{@host}"),
            solver_ingress("*.production.#{@host}"),
            solver_ingress("ledger.example.org"),
            put_in(solver_ingress(good), ["spec", "tls"], [%{"hosts" => [good]}]),
            put_in(
              solver_ingress(good),
              ["spec", "rules", Access.at(0), "http", "paths", Access.at(0), "path"],
              "/"
            ),
            put_in(
              solver_ingress(good),
              ["metadata", "annotations", "traefik.ingress.kubernetes.io/router.middlewares"],
              "x@kubernetescrd"
            )
          ] do
        assert refused_as?(@cert_manager, @addresses, ingress, dir, @solver_policy),
               inspect(ingress["spec"])
      end
    end

    # The operator has no right to either, so RBAC refuses it before a policy.
    test "refuses the operator a solver or an order in ehos-addresses", %{
      dir: dir
    } do
      operator = service_account("operator")
      assert refused_as?(operator, @addresses, solver_pod(), dir)
      assert refused_as?(operator, @addresses, order(@addresses_issuer, dir), dir)
    end
  end

  # The release's revision before this module, which it is rolled back to.
  # stdout alone: a warning of helm's on stderr would not parse.
  defp release_revision do
    {json, 0} =
      System.cmd("helm", [
        "--kube-context",
        context(),
        "-n",
        namespace(),
        "status",
        "ehos",
        "-o",
        "json"
      ])

    json |> Jason.decode!() |> Map.fetch!("version")
  end

  defp context, do: Cluster.context(cluster())

  # Every step runs, whichever fails, and the module fails after them with what did, so the cluster
  # is never left on Pebble unsaid. The console is back once the installation's CA has issued its
  # certificate again; a workload that read the CA at start keeps Pebble's root until it restarts.
  defp restore(revision, dir) do
    {rollback, rolled_back} =
      System.cmd(
        "helm",
        [
          "--kube-context",
          context(),
          "-n",
          namespace(),
          "rollback",
          "ehos",
          to_string(revision),
          "--wait",
          "--timeout",
          "10m"
        ],
        stderr_to_stdout: true
      )

    steps = [
      {"helm rollback to revision #{revision}", {rollback, rolled_back}},
      {"CoreDNS's server block removed",
       kubectl([
         "-n",
         "kube-system",
         "patch",
         "configmap",
         "coredns-custom",
         "--type=merge",
         "-p",
         ~S({"data":{"ehos-acme-test.server":null}})
       ])},
      {"CoreDNS restarted",
       kubectl(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])},
      {"the accounts' Secrets removed",
       kubectl([
         "-n",
         "cert-manager",
         "delete",
         "secret",
         "ehos-acme-console",
         "ehos-acme-addresses",
         "ehos-acme-dns",
         "--ignore-not-found"
       ])},
      {"#{@namespace} removed", kubectl(["delete", "namespace", @namespace, "--wait=false"])}
    ]

    File.rm_rf!(dir)

    failed = for {what, {output, status}} <- steps, status != 0, do: "#{what}:\n#{output}"
    assert failed == [], "the cluster was not restored:\n" <> Enum.join(failed, "\n")

    await("the console's certificate was not issued by ehos-local-ca again", 300, fn ->
      console_issuer() == "ehos-local-ca" and console_ready?()
    end)
  end

  # Pebble's ACME directory over HTTPS, under a CA of the test's own, which the chart gives
  # cert-manager as publicCertificates.caBundle.
  defp pebble_listener_certificate!(dir) do
    ca_key = Path.join(dir, "ca.key")
    ca = Path.join(dir, "ca.crt")
    key = Path.join(dir, "pebble.key")
    csr = Path.join(dir, "pebble.csr")
    cert = Path.join(dir, "pebble.crt")
    ext = Path.join(dir, "pebble.ext")

    openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{ca_key}))

    openssl!(
      ~w(req -x509 -new -key #{ca_key} -subj /CN=pebble-listener-ca -days 2 -out #{ca}) ++
        ["-addext", "basicConstraints=critical,CA:TRUE"]
    )

    openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{key}))
    openssl!(~w(req -new -key #{key} -subj /CN=#{@pebble_host} -out #{csr}))
    File.write!(ext, "subjectAltName=DNS:#{@pebble_host}\n")

    openssl!(
      ~w(x509 -req -in #{csr} -CA #{ca} -CAkey #{ca_key} -CAcreateserial -days 2 -out #{cert}) ++
        ["-extfile", ext]
    )

    kubectl!([
      "-n",
      @namespace,
      "create",
      "secret",
      "generic",
      "pebble-listener",
      "--from-file=tls.crt=#{cert}",
      "--from-file=tls.key=#{key}",
      "--from-file=ca.crt=#{ca}"
    ])

    ca
  end

  defp openssl!(args) do
    {output, status} = System.cmd("openssl", args, stderr_to_stdout: true)
    assert status == 0, "openssl #{Enum.join(args, " ")} exited #{status}:\n#{output}"
  end

  # The Services first, since Unbound's zone and Pebble's resolver name their addresses.
  defp services!(dir) do
    for {name, ports} <- [
          {"acme-dns",
           [
             %{"name" => "dns-udp", "port" => 53, "protocol" => "UDP"},
             %{"name" => "dns-tcp", "port" => 53, "protocol" => "TCP"},
             %{"name" => "api", "port" => 8080, "protocol" => "TCP"}
           ]},
          {"unbound",
           [
             %{"name" => "dns-udp", "port" => 53, "protocol" => "UDP"},
             %{"name" => "dns-tcp", "port" => 53, "protocol" => "TCP"}
           ]},
          {"pebble",
           [
             %{"name" => "acme", "port" => 14_000, "protocol" => "TCP"},
             %{"name" => "management", "port" => 15_000, "protocol" => "TCP"}
           ]}
        ] do
      service = %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{"name" => name, "namespace" => @namespace},
        "spec" => %{"selector" => %{"app" => name}, "ports" => ports}
      }

      kubectl!(["apply", "-f", write!(service, dir)])
    end

    ip = fn namespace, name ->
      kubectl!(["-n", namespace, "get", "service", name, "-o", "jsonpath={.spec.clusterIP}"])
    end

    %{
      acme_dns: ip.(@namespace, "acme-dns"),
      unbound: ip.(@namespace, "unbound"),
      traefik: ip.("ehos-ingress", "traefik")
    }
  end

  defp acme_dns!(dir) do
    config = """
    [general]
    listen = "0.0.0.0:53"
    protocol = "both"
    domain = "_acme-dns.#{@host}"
    nsname = "#{@host}"
    nsadmin = "admin.#{@host}"
    records = [ "_acme-dns.#{@host}. NS #{@host}." ]
    debug = false
    [database]
    engine = "sqlite"
    connection = "/var/lib/acme-dns/acme-dns.db"
    [api]
    ip = "0.0.0.0"
    disable_registration = false
    port = "8080"
    tls = "none"
    corsorigins = []
    use_header = false
    header_name = "X-Forwarded-For"
    [logconfig]
    loglevel = "info"
    logtype = "stdout"
    logformat = "text"
    """

    configmap!(@namespace, "acme-dns", %{"config.cfg" => config})

    deployment!(
      "acme-dns",
      %{
        "image" => @acme_dns,
        "volumeMounts" => [
          %{"name" => "config", "mountPath" => "/etc/acme-dns", "readOnly" => true},
          %{"name" => "data", "mountPath" => "/var/lib/acme-dns"}
        ]
      },
      [
        %{"name" => "config", "configMap" => %{"name" => "acme-dns"}},
        %{"name" => "data", "emptyDir" => %{}}
      ],
      dir
    )
  end

  # One account, as step 3's installer registers it, and its credentials as cert-manager's acmeDNS
  # solver reads them, keyed by the name the certificate is for.
  # Its answer holds the account's password, so a failure says what went wrong and never prints it.
  defp register! do
    {status, output} =
      curl(@namespace, "register", nil, ["--request", "POST", "#{@acme_dns_api}/register"])

    with 0 <- status,
         {:ok, %{"fulldomain" => _, "username" => _, "password" => _} = account} <-
           output |> String.trim() |> Jason.decode() do
      account
    else
      _failed -> flunk("acme-dns registered no account (curl exited #{status})")
    end
  end

  defp accounts!(account, dir) do
    path = Path.join(dir, "acmedns.json")
    File.write!(path, Jason.encode!(%{@host => account}))

    kubectl!([
      "-n",
      "cert-manager",
      "create",
      "secret",
      "generic",
      "ehos-acme-dns",
      "--from-file=acmedns.json=#{path}"
    ])

    # The two account keys, which the installer makes before either issuer (D-158).
    for name <- ["ehos-acme-console", "ehos-acme-addresses"] do
      key = Path.join(dir, "#{name}.key")
      # cert-manager takes an ACME account's key only as RSA (pkg/issuer/acme/setup.go).
      openssl!(~w(genrsa -out #{key} 2048))

      kubectl!([
        "-n",
        "cert-manager",
        "create",
        "secret",
        "generic",
        name,
        "--from-file=tls.key=#{key}"
      ])
    end
  end

  # The company's records for this installation (D-158), the two A records pointing at Traefik,
  # since inside the cluster that is where the server's address leads.
  defp unbound!(ips, account, dir) do
    zone = """
    $ORIGIN #{@host}.
    @ 3600 IN SOA ns.#{@host}. admin.#{@host}. 1 3600 600 86400 60
    @ 3600 IN NS ns.#{@host}.
    ns 60 IN A #{ips.unbound}
    @ 60 IN A #{ips.traefik}
    * 60 IN A #{ips.traefik}
    _acme-dns 60 IN NS #{@host}.
    _acme-challenge 60 IN CNAME #{account["fulldomain"]}.
    """

    config = """
    server:
      interface: 0.0.0.0
      port: 53
      do-daemonize: no
      username: ""
      chroot: ""
      directory: "/"
      use-syslog: no
      logfile: ""
      verbosity: 1
      so-sndbuf: 0
      access-control: 0.0.0.0/0 allow
      do-ip6: no
      qname-minimisation: no
      module-config: "iterator"
      local-zone: "localhost." nodefault
      domain-insecure: "#{@host}."
      cache-max-negative-ttl: 1
    auth-zone:
      name: "#{@host}."
      zonefile: "/etc/unbound/company.zone"
      for-downstream: no
      for-upstream: yes
      fallback-enabled: no
    stub-zone:
      name: "_acme-dns.#{@host}."
      stub-addr: #{ips.acme_dns}
    """

    configmap!(@namespace, "unbound", %{"unbound.conf" => config, "company.zone" => zone})

    deployment!(
      "unbound",
      %{
        "image" => @unbound,
        "args" => ["-d", "-c", "/etc/unbound/unbound.conf"],
        "volumeMounts" => [%{"name" => "config", "mountPath" => "/etc/unbound"}]
      },
      [%{"name" => "config", "configMap" => %{"name" => "unbound"}}],
      dir
    )
  end

  defp pebble!(ips, dir) do
    config = %{
      "pebble" => %{
        "listenAddress" => "0.0.0.0:14000",
        "managementListenAddress" => "0.0.0.0:15000",
        "certificate" => "/etc/pebble/tls.crt",
        "privateKey" => "/etc/pebble/tls.key",
        "httpPort" => 80,
        "tlsPort" => 443,
        "ocspResponderURL" => "",
        "externalAccountBindingRequired" => false
      }
    }

    configmap!(@namespace, "pebble", %{"pebble.json" => Jason.encode!(config)})

    deployment!(
      "pebble",
      %{
        "image" => @pebble,
        "args" => ["-config", "/etc/pebble-config/pebble.json", "-dnsserver", "#{ips.unbound}:53"],
        # No wait before a validation, and no nonce refused at random, so the test is not slowed
        # by what Pebble does to exercise clients.
        "env" => [
          %{"name" => "PEBBLE_VA_NOSLEEP", "value" => "1"},
          %{"name" => "PEBBLE_WFE_NONCEREJECT", "value" => "0"}
        ],
        "volumeMounts" => [
          %{"name" => "tls", "mountPath" => "/etc/pebble", "readOnly" => true},
          %{"name" => "config", "mountPath" => "/etc/pebble-config", "readOnly" => true}
        ]
      },
      [
        %{"name" => "tls", "secret" => %{"secretName" => "pebble-listener"}},
        %{"name" => "config", "configMap" => %{"name" => "pebble"}}
      ],
      dir
    )
  end

  # Pebble makes a new root each time it starts; this is the one its chains end at now.
  defp pebble_root!(dir) do
    secret = %{"ca.crt" => File.read!(Path.join(dir, "ca.crt"))}
    configmap!(@namespace, "pebble-listener-ca", secret)

    {0, root} =
      curl(
        @namespace,
        "pebble-root",
        nil,
        [
          "--cacert",
          "/etc/ehos/ca.crt",
          "https://#{@pebble_host}:15000/roots/0"
        ],
        "pebble-listener-ca"
      )

    File.write!(Path.join(dir, "pebble-root.pem"), root)
    root
  end

  # The server's resolver, for the two names CoreDNS's rule leaves to it.
  defp coredns!(ips) do
    server = """
    _acme-challenge.#{@host}:53 _acme-dns.#{@host}:53 {
        forward . #{ips.unbound}
    }
    """

    kubectl!([
      "-n",
      "kube-system",
      "patch",
      "configmap",
      "coredns-custom",
      "--type=merge",
      "-p",
      Jason.encode!(%{"data" => %{"ehos-acme-test.server" => server}})
    ])

    kubectl!(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])
    kubectl!(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])
  end

  # The release as step 3's installer will set it, over the values it has.
  defp upgrade!(pebble_ca, root, dir) do
    root_file = Path.join(dir, "pebble-root.pem")
    File.write!(root_file, root)

    {output, status} =
      System.cmd(
        "helm",
        [
          "--kube-context",
          context(),
          "-n",
          namespace(),
          "upgrade",
          "ehos",
          "deploy/charts/ehos",
          "--reuse-values",
          "--set",
          "publicCertificates.enabled=true",
          "--set",
          "publicCertificates.server=https://#{@pebble_host}:14000/dir",
          "--set-file",
          "publicCertificates.caBundle=#{pebble_ca}",
          "--set",
          "publicCertificates.console.acmeDNS.host=#{@acme_dns_api}",
          "--set",
          "governance.ingress.tls.clusterIssuer=#{@console_issuer}",
          "--set",
          "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@console_issuer}",
          "--set",
          "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@addresses_issuer}",
          "--set-file",
          "environments.caCertificate=#{root_file}",
          "--wait",
          "--timeout",
          "10m"
        ],
        stderr_to_stdout: true
      )

    assert status == 0, "helm upgrade exited #{status}:\n#{output}"
  end

  defp console_issuer, do: secret_issuer(namespace(), @console_tls)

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

  defp console_ready? do
    kubectl([
      "-n",
      namespace(),
      "get",
      "certificate",
      @console_tls,
      "-o",
      ~S'jsonpath={.status.conditions[?(@.type=="Ready")].status}'
    ]) == {"True", 0}
  end

  # A handshake with this machine's port 443, verified against `cacerts`, a PEM or a file.
  defp handshake(cacerts) do
    trust =
      if File.exists?(cacerts),
        do: [cacertfile: String.to_charlist(cacerts)],
        else: [cacerts: ders(cacerts)]

    case :ssl.connect(
           ~c"127.0.0.1",
           cluster().https_port,
           [
             verify: :verify_peer,
             server_name_indication: String.to_charlist(@host),
             customize_hostname_check: [
               match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
             ]
           ] ++ trust,
           10_000
         ) do
      {:ok, socket} ->
        {:ok, certificate} = :ssl.peercert(socket)
        :ssl.close(socket)
        {:ok, certificate}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ders(pem), do: for({:Certificate, der, _} <- :public_key.pem_decode(pem), do: der)

  defp governance_pods do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "pods",
      "-l",
      "app.kubernetes.io/component=governance",
      "-o",
      "jsonpath={range .items[*]}{.metadata.uid}={.status.containerStatuses[0].restartCount} {end}"
    ])
    |> last_line()
  end

  defp configmap!(namespace, name, data) do
    manifest = %{
      "apiVersion" => "v1",
      "kind" => "ConfigMap",
      "metadata" => %{"name" => name, "namespace" => namespace},
      "data" => data
    }

    path =
      Path.join(
        System.tmp_dir!(),
        "#{namespace}-#{name}-#{System.unique_integer([:positive])}.json"
      )

    File.write!(path, Jason.encode!(manifest))
    kubectl!(["apply", "-f", path])
    File.rm(path)
  end

  defp deployment!(name, container, volumes, dir) do
    manifest = %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => %{"name" => name, "namespace" => @namespace},
      "spec" => %{
        "selector" => %{"matchLabels" => %{"app" => name}},
        "template" => %{
          "metadata" => %{"labels" => %{"app" => name}},
          "spec" => %{
            "automountServiceAccountToken" => false,
            "containers" => [Map.put(container, "name", name)],
            "volumes" => volumes
          }
        }
      }
    }

    kubectl!(["apply", "-f", write!(manifest, dir)])
    kubectl!(["-n", @namespace, "rollout", "status", "deployment/#{name}", "--timeout=3m"])
  end

  # Runs curl once in a pod of `namespace`, with the ConfigMap `ca` at /etc/ehos, and returns its
  # exit status and what it printed. A `host` under `*.localhost`, which curl would send to
  # loopback itself (RFC 6761), is resolved by the pod's resolver first and curl sent there.
  defp curl(namespace, name, host, args, ca \\ "ehos-ca") do
    pod = "#{name}-#{System.unique_integer([:positive])}"

    connect =
      if host,
        do:
          "ip=$(getent hosts #{host} | cut -d ' ' -f 1); " <>
            ~s(set -- --connect-to "#{host}:443:$ip:443" "$@";),
        else: ""

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod, "namespace" => namespace},
      "spec" => %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 100,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "curl",
            "image" => @curl,
            "command" => [
              "sh",
              "-c",
              connect <> ~S( exec curl --silent --show-error --fail --max-time 20 "$@"),
              "probe" | args
            ],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "readOnlyRootFilesystem" => true,
              "capabilities" => %{"drop" => ["ALL"]}
            },
            "volumeMounts" => [%{"name" => "ca", "mountPath" => "/etc/ehos", "readOnly" => true}]
          }
        ],
        "volumes" => [%{"name" => "ca", "configMap" => %{"name" => ca, "optional" => true}}]
      }
    }

    path = Path.join(System.tmp_dir!(), "#{namespace}-#{pod}.json")
    File.write!(path, Jason.encode!(manifest))
    kubectl!(["apply", "-f", path])
    File.rm(path)

    kubectl!([
      "-n",
      namespace,
      "wait",
      "pod/#{pod}",
      "--for=jsonpath={.status.containerStatuses[0].state.terminated.reason}",
      "--timeout=3m"
    ])

    status =
      kubectl!([
        "-n",
        namespace,
        "get",
        "pod",
        pod,
        "-o",
        "jsonpath={.status.containerStatuses[0].state.terminated.exitCode}"
      ])

    output = kubectl!(["-n", namespace, "logs", pod])
    kubectl(["-n", namespace, "delete", "pod", pod, "--wait=false"])
    {String.to_integer(status), output}
  end

  # What every address's Ingress carries, as the chart gives it to the operator.
  defp address_annotations do
    settings =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        ~S'jsonpath={.spec.template.spec.containers[0].env[?(@.name=="EHOS_ENVIRONMENT_SETTINGS")].value}'
      ])
      |> Jason.decode!()

    Map.put(settings["ingress"]["annotations"], "kubernetes.io/ingress.class", "traefik")
  end

  defp address_service(name) do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => name, "namespace" => @addresses},
      "spec" => %{
        "type" => "ExternalName",
        "externalName" => "ehos-governance.#{namespace()}.svc.cluster.local",
        "ports" => [%{"name" => "http", "port" => 80}]
      }
    }
  end

  defp address_ingress(name, host) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{
        "name" => name,
        "namespace" => @addresses,
        "annotations" => address_annotations()
      },
      "spec" => %{
        "tls" => [%{"hosts" => [host], "secretName" => "ehos-tls-#{name}"}],
        "rules" => [
          %{
            "host" => host,
            "http" => %{
              "paths" => [
                %{
                  "path" => "/",
                  "pathType" => "Prefix",
                  "backend" => %{"service" => %{"name" => name, "port" => %{"number" => 80}}}
                }
              ]
            }
          }
        ]
      }
    }
  end

  defp admin, do: nil

  defp certificate(issuer, names, changes \\ %{}) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "Certificate",
      "metadata" => %{"name" => "acme-test-#{System.unique_integer([:positive])}"},
      "spec" =>
        Map.merge(
          %{
            "secretName" => "acme-test-tls",
            "dnsNames" => names,
            "issuerRef" => %{
              "name" => issuer,
              "kind" => "ClusterIssuer",
              "group" => "cert-manager.io"
            }
          },
          changes
        )
    }
  end

  defp csr!(dir) do
    base = Path.join(dir, "csr-#{System.unique_integer([:positive])}")

    openssl!(
      ~w(req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes) ++
        [
          "-subj",
          "/CN=ledger.production.#{@host}",
          "-keyout",
          base <> ".key",
          "-out",
          base <> ".csr"
        ]
    )

    File.read!(base <> ".csr")
  end

  defp certificate_request(issuer, dir) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "CertificateRequest",
      "metadata" => %{"name" => "acme-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "request" => Base.encode64(csr!(dir)),
        "issuerRef" => %{
          "name" => issuer,
          "kind" => "ClusterIssuer",
          "group" => "cert-manager.io"
        }
      }
    }
  end

  defp signing_request(signer, dir) do
    %{
      "apiVersion" => "certificates.k8s.io/v1",
      "kind" => "CertificateSigningRequest",
      "metadata" => %{"name" => "acme-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "request" => Base.encode64(csr!(dir)),
        "signerName" => signer,
        "usages" => ["digital signature", "key encipherment", "server auth"]
      }
    }
  end

  @solver_label %{"acme.cert-manager.io/http01-solver" => "true"}

  # A solver as cert-manager v1.21 makes it (pkg/issuer/acme/http/pod.go, service.go, ingress.go).
  defp solver_pod do
    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"generateName" => "cm-acme-http-solver-", "labels" => @solver_label},
      "spec" => %{
        "automountServiceAccountToken" => false,
        "restartPolicy" => "OnFailure",
        "securityContext" => %{
          "runAsNonRoot" => true,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "acmesolver",
            "image" => @solver,
            "args" => [
              "--listen-port=8089",
              "--domain=ledger.production.#{@host}",
              "--token=t",
              "--key=k"
            ],
            "ports" => [%{"name" => "http", "containerPort" => 8089}],
            "securityContext" => %{
              "readOnlyRootFilesystem" => true,
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }
  end

  defp solver_service do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => "cm-acme-http-solver-test", "labels" => @solver_label},
      "spec" => %{
        "type" => "ClusterIP",
        "selector" => @solver_label,
        "ports" => [%{"name" => "http", "port" => 8089, "targetPort" => 8089}]
      }
    }
  end

  defp solver_ingress(host) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{
        "generateName" => "cm-acme-http-solver-",
        "labels" => @solver_label,
        "annotations" => %{
          "kubernetes.io/ingress.class" => "traefik",
          "nginx.ingress.kubernetes.io/whitelist-source-range" => "0.0.0.0/0,::/0"
        }
      },
      "spec" => %{
        "rules" => [
          %{
            "host" => host,
            "http" => %{
              "paths" => [
                %{
                  "path" => "/.well-known/acme-challenge/token",
                  "pathType" => "ImplementationSpecific",
                  "backend" => %{
                    "service" => %{
                      "name" => "cm-acme-http-solver-test",
                      "port" => %{"number" => 8089}
                    }
                  }
                }
              ]
            }
          }
        ]
      }
    }
  end

  defp order(issuer, dir) do
    %{
      "apiVersion" => "acme.cert-manager.io/v1",
      "kind" => "Order",
      "metadata" => %{"name" => "acme-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "request" => Base.encode64(csr!(dir)),
        "issuerRef" => %{
          "name" => issuer,
          "kind" => "ClusterIssuer",
          "group" => "cert-manager.io"
        },
        "dnsNames" => ["ledger.production.#{@host}"]
      }
    }
  end

  # A request made with --dry-run=server, as `user` or the cluster's administrator, so the API
  # server authorizes, validates and admits it in full and nothing is made.
  defp dry_run(user, namespace, object, dir) do
    as = if user, do: ["--as", user], else: []
    ns = if namespace, do: ["-n", namespace], else: []
    kubectl(as ++ ns ++ ["create", "--dry-run=server", "-f", write!(object, dir)])
  end

  defp admitted?(user, namespace, object, dir) do
    case dry_run(user, namespace, object, dir) do
      {_output, 0} -> true
      {output, _status} -> flunk("#{object["kind"]} refused:\n#{output}")
    end
  end

  # Refused by one of EHOS's admission policies, not by RBAC or validation, unless `user` is not
  # cert-manager:
  # then any refusal counts, since the account must not write there at all.
  defp refused?(namespace, object, dir), do: refused_as?(nil, namespace, object, dir)

  defp refused_as?(user, namespace, object, dir, policies \\ @policies) do
    case dry_run(user, namespace, object, dir) do
      {_output, 0} ->
        false

      {output, _status} ->
        policy? = output =~ policies

        (policy? or (user not in [nil, @cert_manager] and output =~ "forbidden")) ||
          flunk("#{object["kind"]} refused, but not by a policy:\n#{output}")
    end
  end
end

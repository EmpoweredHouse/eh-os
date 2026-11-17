defmodule Ehos.Cluster.PublicCertificatesTest do
  # D-158, D-155 (#1195): an installation with public certificates, against Pebble, Let's Encrypt's
  # test server, and acme-dns, in the cluster. The console's certificate is issued by DNS-01
  # through acme-dns, an address's by HTTP-01 through Traefik, each from an account of its own;
  # a workload verifies EHOS with Pebble's root alone; the console's certificate is renewed while
  # the governance plane keeps running; and admission holds each account to its names.
  #
  # The cluster runs the installation's own CA for every other cluster test, so this module is
  # excluded from `mix test --only cluster` and runs on a cluster of its own, in the full run's
  # shard `mix test --only public_certificates` (D-183). It upgrades the release with public certificates, and
  # rolls it back to the revision it found when it ends.
  #
  # Unbound stands in for the company's DNS and the resolver Let's Encrypt asks: it holds the
  # company's records for ehos.localhost as a zone and follows the CNAME into acme-dns's, which a
  # stub zone sends to acme-dns. CoreDNS sends the two names its own rule leaves out to Unbound,
  # as a server's resolver would send them to the internet. Pebble does not check CAA records.
  #
  # acme-dns, its pull credential, its account and the two account keys are made by the
  # installer's own code (`EhosPlatform.PublicCertificates`, #1236), in `ehos-acme-dns`, with the
  # image it pins, and so are the two ACME ClusterIssuers, from the chart rendered with the values
  # the upgrade gives it. The company's records are Unbound's zone here, so the installer's check
  # of them at the authoritative name servers is its own unit tests'.
  #
  # Not `use Ehos.ClusterCase`, which tags the module `:cluster`: `--only cluster` runs a test whose
  # tag has any value, `cluster: false` included. Its helpers are imported alone.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase
  import Ehos.ClusterAcme, only: [configmap!: 3, curl: 4, ders: 1, openssl!: 1]

  alias Ehos.ClusterAcme
  alias Ehos.ClusterRelease
  alias EhosPlatform.PublicCertificates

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

  @acme_dns_namespace "ehos-acme-dns"
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"

  setup_all do
    ClusterAcme.assert_restore_time!()
    dir = Path.join(System.tmp_dir!(), "ehos-acme-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    # It holds the release's values, which can hold a credential, and the listener CA's key; and
    # chmod refuses a directory another user made first under this name.
    File.chmod!(dir, 0o700)
    revision = ClusterRelease.revision()

    on_exit(fn -> restore(revision, dir) end)

    ClusterAcme.await_gone!([@namespace, @acme_dns_namespace])

    kubectl!(["create", "namespace", @namespace])
    pebble_ca = ClusterAcme.listener_certificate!(@namespace, dir)
    target = ClusterAcme.installer(@host)
    # acme-dns's image is a private package, pulled with the credential ehos-system holds.
    :ok = PublicCertificates.pull_credential(target, nil)
    {:ok, challenge} = PublicCertificates.acme_dns(target)
    :ok = PublicCertificates.account_keys(target)
    ips = ClusterAcme.services!(@namespace, dir)
    ClusterAcme.unbound!(@namespace, ips, %{@host => challenge}, dir)
    ClusterAcme.pebble!(@namespace, ips, dir)
    root = ClusterAcme.root!(@namespace, dir)
    ClusterAcme.coredns!("ehos-acme-test", [@host], ips)
    values = ClusterAcme.chart_values(@namespace, pebble_ca, dir)

    {:ok, _accounts} =
      PublicCertificates.issuers(target, fn -> {:ok, ClusterRelease.render!(values, dir)} end)

    ClusterRelease.upgrade!(values)

    await("the console's certificate was not issued by #{@console_issuer}", 300, fn ->
      ClusterAcme.console_issued_by?(@console_issuer)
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
      assert ders(given) == ders(File.read!(ClusterAcme.root_file(dir)))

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

      assert ClusterAcme.secret_issuer(@addresses, "ehos-tls-#{name}") == @addresses_issuer

      # The Certificate ready, Traefik serves its own default certificate for the host until it
      # loads the Secret cert-manager wrote (#1348). The workload asks once that one is served.
      assert {:ok, _certificate} = ClusterAcme.await_served(host, root)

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

  # Every step runs, whichever fails, and the module fails after them with what did, so the cluster
  # is never left on Pebble unsaid. The console is back once the installation's CA has issued its
  # certificate again; a workload that read the CA at start keeps Pebble's root until it restarts.
  defp restore(revision, dir) do
    steps =
      [{"helm rollback to revision #{revision}", ClusterRelease.rollback(revision)}] ++
        ClusterAcme.coredns_removed("ehos-acme-test") ++
        ClusterAcme.accounts_removed(@namespace)

    File.rm_rf!(dir)
    ClusterAcme.assert_restored!(ClusterAcme.failures(steps))

    await("the console's certificate was not issued by ehos-local-ca again", 300, fn ->
      ClusterAcme.console_issued_by?("ehos-local-ca")
    end)
  end

  defp handshake(cacerts), do: ClusterAcme.handshake(@host, cacerts)

  defp console_issuer, do: ClusterAcme.secret_issuer(namespace(), @console_tls)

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
            "image" => ClusterAcme.solver_image(),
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

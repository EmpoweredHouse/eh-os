defmodule Ehos.Cluster.MappedDomainsTest do
  # D-155 (#1250): what admission holds for a domain of the company's own mapped to an application's
  # entry, on an installation with public certificates and one allowed domain. The operator writes a
  # mapping's Ingress only under an allowed domain, named after its one host, with TLS and the
  # addresses' annotations; cert-manager's controller certifies and solves a challenge for a name
  # under an allowed domain, never the console's host, a wildcard or another name.
  #
  # Admission needs no ACME server: the release is upgraded with public certificates against a
  # directory that is not there, waiting for its workloads but not for what can never be ready, and
  # rolled back to the revision it found when the module ends. The console's and the addresses'
  # certificates then name ACME accounts that never register, so none is issued: each keeps its
  # Secret meanwhile, and the installation's CA issues them again after the rollback, which the
  # module waits for. Each request but one is a server-side dry run. The solver's pod and Service,
  # and a signing request for the account's signer, are public_certificates_test.exs's, which no
  # mapped domain changes.
  #
  # Not `use Ehos.ClusterCase`, which tags the module `:cluster`: it runs in the Cluster job's
  # public-certificates step, after every other cluster test, as public_certificates_test.exs does.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase

  alias Ehos.Dev.Cluster

  @moduletag :public_certificates
  @moduletag evidence: "D-155"
  @moduletag timeout: :timer.minutes(20)

  @addresses "ehos-addresses"
  @cert_manager "system:serviceaccount:cert-manager:cert-manager"
  @host "ehos.localhost"
  @allowed "client.test"
  @domain "ledger.client.test"
  @issuer "ehos-acme-addresses"
  @console_issuer "ehos-acme-console"
  @console_tls "ehos-governance-tls"
  # An address's ExternalName Service, by the form of its name (Ehos.Operator.Workload).
  @address "ehos-address-" <> String.duplicate("0", 20)
  @solver_label %{"acme.cert-manager.io/http01-solver" => "true"}

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-mapped-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    revision = release_revision()

    on_exit(fn -> restore(revision, dir) end)

    # A run stopped before its own on_exit leaves the one real route the tests make.
    kubectl!(["-n", @addresses, "delete", "ingress", @domain, "--ignore-not-found"])
    upgrade!()
    annotations = address_annotations()
    in_force!(annotations, dir)
    %{dir: dir, annotations: annotations}
  end

  describe "a mapping's Ingress, from the operator" do
    test "is admitted under an allowed domain, named after its host, with TLS and the addresses' annotations",
         %{dir: dir, annotations: annotations} do
      assert create_as(operator(), @addresses, mapped(@domain, annotations), dir) == :allowed
      assert create_as(operator(), @addresses, mapped(@allowed, annotations), dir) == :allowed
    end

    test "is refused for any other name, shape or annotation", %{
      dir: dir,
      annotations: annotations
    } do
      cases = [
        {"outside the allowed domains", mapped("ledger.other.test", annotations)},
        # Refused here by the allowed list too, since no parent of ehos.localhost can be allowed;
        # the chart's tests hold the rule that leaves out the console's host and every name under it.
        {"the console's host", mapped(@host, annotations)},
        {"a name under the console's host", mapped("ledger.production.#{@host}", annotations)},
        {"a name other than its host",
         mapped(@domain, annotations) |> put_in(["metadata", "name"], "www.#{@allowed}")},
        {"other annotations",
         mapped(
           @domain,
           Map.put(annotations, "traefik.ingress.kubernetes.io/router.priority", "9")
         )},
        {"no TLS", mapped(@domain, annotations) |> pop_in(["spec", "tls"]) |> elem(1)},
        {"TLS from another Secret",
         put_in(mapped(@domain, annotations), ["spec", "tls"], [
           %{"hosts" => [@domain], "secretName" => "ehos-tls-other"}
         ])},
        {"a backend that is not an address",
         put_in(
           mapped(@domain, annotations),
           [
             "spec",
             "rules",
             Access.at(0),
             "http",
             "paths",
             Access.at(0),
             "backend",
             "service",
             "name"
           ],
           "ehos-governance"
         )}
      ]

      answers = create_each_as(operator(), @addresses, Enum.map(cases, &elem(&1, 1)), dir)

      for {{what, _ingress}, answer} <- Enum.zip(cases, answers) do
        assert answer == {:denied, "ehos-operator-writes"}, "#{what}: #{inspect(answer)}"
      end
    end

    # Made for real: the second is refused by its name, and cert-manager asks the ACME account for
    # the first one's certificate, which admission lets it.
    test "is one per domain, and is certified by the addresses' account", %{
      dir: dir,
      annotations: annotations
    } do
      on_exit(fn ->
        kubectl(["-n", @addresses, "delete", "ingress", @domain, "--ignore-not-found"])
      end)

      path = write!(mapped(@domain, annotations), dir)

      assert {_output, 0} = kubectl(["--as", operator(), "-n", @addresses, "create", "-f", path])
      assert {output, 1} = kubectl(["--as", operator(), "-n", @addresses, "create", "-f", path])
      assert output =~ "AlreadyExists"

      issuer =
        await("cert-manager did not make the domain's Certificate", 120, fn ->
          case kubectl([
                 "-n",
                 @addresses,
                 "get",
                 "certificate",
                 "ehos-tls-#{@domain}",
                 "-o",
                 "jsonpath={.spec.issuerRef.name}"
               ]) do
            {name, 0} when name != "" -> name
            _not_yet -> nil
          end
        end)

      assert issuer == @issuer
    end
  end

  describe "the addresses' ACME account, for cert-manager's controller" do
    # A Certificate is held by what it asks for, whoever makes it, as public_certificates_test.exs
    # asks as the cluster's administrator.
    test "certifies a name under an allowed domain in ehos-addresses", %{dir: dir} do
      assert admin_create(@addresses, certificate([@domain]), dir) == :allowed
      assert admin_create(@addresses, certificate([@allowed]), dir) == :allowed
    end

    test "certifies no other name, and nowhere else", %{dir: dir} do
      cases = [
        {@addresses, certificate(["ledger.other.test"])},
        {@addresses, certificate([@host])},
        {@addresses, certificate(["*.#{@allowed}"])},
        {@addresses, certificate([@domain, "ledger.other.test"])},
        {@addresses, certificate([@domain], %{"ipAddresses" => ["192.0.2.1"]})}
      ]

      for {namespace, manifest} <- cases do
        assert admin_create(namespace, manifest, dir) == {:denied, "ehos-acme-issuers"},
               inspect(manifest["spec"])
      end

      assert admin_create(namespace(), certificate([@domain]), dir) ==
               {:denied, "ehos-acme-issuers"}
    end

    test "is asked for a certificate by no account but cert-manager's", %{dir: dir} do
      assert {:forbidden, _output} =
               create_as(operator(), @addresses, certificate([@domain]), dir)
    end

    test "answers a challenge for a name under an allowed domain", %{dir: dir} do
      assert create_as(@cert_manager, @addresses, solver_ingress(@domain), dir) == :allowed
    end

    test "answers no challenge for another name, a wildcard or with TLS", %{dir: dir} do
      cases = [
        solver_ingress("ledger.other.test"),
        solver_ingress(@host),
        solver_ingress("*.#{@allowed}"),
        put_in(solver_ingress(@domain), ["spec", "tls"], [
          %{"hosts" => [@domain], "secretName" => "ehos-tls-#{@domain}"}
        ])
      ]

      for {manifest, answer} <-
            Enum.zip(cases, create_each_as(@cert_manager, @addresses, cases, dir)) do
        assert answer == {:denied, "ehos-acme-solver"}, inspect(manifest["spec"])
      end
    end
  end

  defp operator, do: service_account("operator")

  # As create_as/4 answers, for the cluster's administrator, whom no role refuses.
  defp admin_create(namespace, manifest, dir) do
    case kubectl(["-n", namespace, "create", "--dry-run=server", "-f", write!(manifest, dir)]) do
      {_output, 0} -> :allowed
      {output, _status} -> denied(output)
    end
  end

  defp denied(output) do
    case Regex.run(~r/ValidatingAdmissionPolicy '([^']+)' with binding '[^']+' denied/, output) do
      [_match, policy] -> {:denied, policy}
      nil -> {:error, output}
    end
  end

  defp context, do: Cluster.context(cluster())

  defp helm(args),
    do:
      System.cmd("helm", ["--kube-context", context(), "-n", namespace() | args],
        stderr_to_stdout: true
      )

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

  # The release with public certificates from an ACME directory that is not there, and one allowed
  # domain, over the values it has.
  defp upgrade! do
    {output, status} =
      helm([
        "upgrade",
        "ehos",
        "deploy/charts/ehos",
        "--reuse-values",
        "--set",
        "publicCertificates.enabled=true",
        "--set",
        "publicCertificates.server=https://acme.invalid/directory",
        "--set",
        "publicCertificates.console.acmeDNS.host=http://acme-dns.invalid:8080",
        "--set",
        "environments.domains.allowed={#{@allowed}}",
        # The base install names the installation's own CA, which the chart refuses beside public
        # certificates: each certificate is then an ACME account's.
        "--set",
        "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@console_issuer}",
        "--set",
        "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@issuer}",
        # Workloads, not custom resources: the console's Certificate and the two ACME ClusterIssuers
        # are never ready against a directory that is not there, and `--wait` alone waits for them.
        "--wait=legacy",
        "--timeout",
        "10m"
      ])

    assert status == 0, "helm upgrade exited #{status}:\n#{output}"
  end

  # Admission policies are not workloads, and the API server takes a moment to enforce a new one.
  # The three rules the tests ask must each answer as only the new one does: a mapping's Ingress,
  # which the rule before refused, admitted; a certificate and a challenge for another domain,
  # which no rule refused before, refused. The last answers are in the failure, so an object a
  # killed run left behind does not read as a rule not yet in force.
  @in_force [:allowed, {:denied, "ehos-acme-issuers"}, {:denied, "ehos-acme-solver"}]

  defp in_force!(annotations, dir) do
    ask = fn ->
      [
        create_as(operator(), @addresses, mapped(@domain, annotations), dir),
        admin_create(@addresses, certificate(["ledger.other.test"]), dir),
        create_as(@cert_manager, @addresses, solver_ingress("ledger.other.test"), dir)
      ]
    end

    answers =
      Enum.reduce_while(1..60, nil, fn attempt, _answers ->
        if attempt > 1, do: Process.sleep(2_000)
        answers = ask.()
        if answers == @in_force, do: {:halt, answers}, else: {:cont, answers}
      end)

    assert answers == @in_force,
           "the mapped domain's admission rules were not in force within 2 minutes: " <>
             inspect(answers)
  end

  defp restore(revision, dir) do
    File.rm_rf!(dir)

    {output, status} =
      helm(["rollback", "ehos", to_string(revision), "--wait=legacy", "--timeout", "10m"])

    assert status == 0, "helm rollback to revision #{revision} exited #{status}:\n#{output}"

    # As public_certificates_test.exs leaves it, for the module that runs after this one.
    await("the console's certificate was not issued by ehos-local-ca again", 300, fn ->
      kubectl([
        "-n",
        namespace(),
        "get",
        "certificate",
        @console_tls,
        "-o",
        ~S'jsonpath={.spec.issuerRef.name} {.status.conditions[?(@.type=="Ready")].status}'
      ]) == {"ehos-local-ca True", 0}
    end)
  end

  # What every address's Ingress carries, which a mapping's carries too: the annotations the chart
  # gives the operator, and its class as Traefik's annotation.
  defp address_annotations do
    {json, 0} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        ~S'jsonpath={.spec.template.spec.containers[0].env[?(@.name=="EHOS_ENVIRONMENT_SETTINGS")].value}'
      ])

    %{"ingress" => %{"className" => class, "annotations" => annotations}} = Jason.decode!(json)
    Map.put(annotations, "kubernetes.io/ingress.class", class)
  end

  defp mapped(domain, annotations) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{
        "name" => domain,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/application" => "ledger",
          "ehos.empowered.house/environment" => "production",
          "ehos.empowered.house/host" => "ledger",
          "ehos.empowered.house/namespace-uid" => "6c1f0e3a-0000-4000-8000-000000000000",
          "ehos.empowered.house/mapped" => "true"
        },
        "annotations" => annotations
      },
      "spec" => %{
        "rules" => [
          %{
            "host" => domain,
            "http" => %{
              "paths" => [
                %{
                  "path" => "/",
                  "pathType" => "Prefix",
                  "backend" => %{"service" => %{"name" => @address, "port" => %{"name" => "web"}}}
                }
              ]
            }
          }
        ],
        "tls" => [%{"hosts" => [domain], "secretName" => "ehos-tls-#{domain}"}]
      }
    }
  end

  defp certificate(names, changes \\ %{}) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "Certificate",
      "metadata" => %{"name" => "mapped-test-#{System.unique_integer([:positive])}"},
      "spec" =>
        Map.merge(
          %{
            "secretName" => "mapped-test-tls",
            "dnsNames" => names,
            "issuerRef" => %{
              "name" => @issuer,
              "kind" => "ClusterIssuer",
              "group" => "cert-manager.io"
            }
          },
          changes
        )
    }
  end

  # As cert-manager v1.21 makes one for an HTTP-01 challenge (public_certificates_test.exs).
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
end

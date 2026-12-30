defmodule Ehos.Cluster.LocalCaTest do
  # D-62: the local cluster's CA is behind one ClusterIssuer, which an admission policy confines:
  # ehos-system may be certified for the console's name, ehos-addresses for the names of the
  # environment a certificate's label names (D-117, #828) and, with no such label, for the MCP
  # server's name alone (D-215, ehos_platform 0.24.0, #2095) or the role ei's (D-EI), and nothing
  # else for anything; an environment's namespace, where EHOS before 0.16.0 kept applications'
  # addresses, no longer for its own environment's names either (ehos_platform 0.10.0, #846). Each
  # request is made with --dry-run=server, as the cluster's administrator, so only the policy
  # refuses it.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-62"

  @policy "ehos-local-ca"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-local-ca-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    name = "cluster-test-ca-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{name}"

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{managed} was not made", 60, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", managed]))
    end)

    %{name: name, managed: managed}
  end

  defp certificate(names, changes \\ %{}) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "Certificate",
      "metadata" => %{"name" => "cluster-test-#{System.unique_integer([:positive])}"},
      "spec" =>
        Map.merge(
          %{
            "secretName" => "cluster-test-tls",
            "dnsNames" => names,
            "issuerRef" => %{
              "name" => "ehos-local-ca",
              "kind" => "ClusterIssuer",
              "group" => "cert-manager.io"
            }
          },
          changes
        )
    }
  end

  # A real request, since the API server validates one before any policy sees it.
  defp signing_request(dir) do
    base = Path.join(dir, "csr-#{System.unique_integer([:positive])}")

    {_progress, 0} =
      System.cmd(
        "openssl",
        [
          "req",
          "-new",
          "-newkey",
          "ec",
          "-pkeyopt",
          "ec_paramgen_curve:prime256v1",
          "-nodes",
          "-subj",
          "/CN=ledger.production.ehos.localhost",
          "-keyout",
          base <> ".key",
          "-out",
          base <> ".csr"
        ],
        stderr_to_stdout: true
      )

    File.read!(base <> ".csr")
  end

  # As the cluster's administrator, whom only an admission policy can refuse.
  defp admitted(namespace, manifest, dir) do
    case kubectl(["-n", namespace, "create", "--dry-run=server", "-f", write!(manifest, dir)]) do
      {_output, 0} -> :allowed
      {output, _status} -> refusal(output)
    end
  end

  # The admission policy that refused, or what refused otherwise.
  defp refusal(output) do
    case Regex.run(~r/ValidatingAdmissionPolicy '([^']+)' with binding/, output) do
      [_match, policy] -> {:denied, policy}
      nil -> {:error, output}
    end
  end

  test "an environment's namespace is refused even its own environment's names", %{
    name: name,
    managed: managed,
    tmp_dir: dir
  } do
    assert admitted(managed, certificate(["ledger.#{name}.ehos.localhost"]), dir) ==
             {:denied, @policy}
  end

  # Refused for the namespace alone since ehos_platform 0.10.0 (#846); what a certificate may
  # hold is tried in ehos-addresses below.
  test "an environment's namespace is refused the console's name, another environment's, a deeper one, and a CA",
       %{name: name, managed: managed, tmp_dir: dir} do
    for {manifest, why} <- [
          {certificate(["ehos.localhost"]), "the console's name"},
          {certificate(["ledger.staging.ehos.localhost"]), "another environment's"},
          {certificate(["a.ledger.#{name}.ehos.localhost"]), "a name deeper than one label"},
          {certificate(["*.#{name}.ehos.localhost"]), "a wildcard"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{"isCA" => true}), "a CA"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{"ipAddresses" => ["10.0.0.1"]}),
           "an IP address"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{"commonName" => "ehos.localhost"}),
           "the console's name as its common name"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{
             "literalSubject" => "CN=ehos.localhost"
           }), "a literal subject"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{
             "subject" => %{"organizations" => ["EmpoweredHouse"]}
           }), "a subject"},
          {certificate(["ledger.#{name}.ehos.localhost"], %{"usages" => ["client auth"]}),
           "client authentication"}
        ] do
      assert admitted(managed, manifest, dir) == {:denied, @policy}, why
    end
  end

  # D-117: cert-manager copies an address's Ingress's labels to its certificate.
  defp labelled(certificate, environment),
    do:
      put_in(certificate, ["metadata", "labels"], %{
        "ehos.empowered.house/environment" => environment
      })

  test "ehos-addresses is certified for the names of the environment a certificate's label names",
       %{name: name, tmp_dir: dir} do
    assert admitted(
             "ehos-addresses",
             labelled(certificate(["ledger.#{name}.ehos.localhost"]), name),
             dir
           ) == :allowed
  end

  test "ehos-addresses is certified for the MCP server's name, with no environment's label",
       %{tmp_dir: dir} do
    assert admitted("ehos-addresses", certificate(["mcp.ehos.localhost"]), dir) == :allowed
  end

  test "ehos-addresses is refused the MCP server's name with an environment's label or beside another name",
       %{name: name, tmp_dir: dir} do
    for {manifest, why} <- [
          {labelled(certificate(["mcp.ehos.localhost"]), name), "an environment's label"},
          {certificate(["mcp.ehos.localhost", "ehos.localhost"]), "the console's name beside it"},
          {certificate(["mcp.ehos.localhost", "ledger.#{name}.ehos.localhost"]),
           "an environment's name beside it"}
        ] do
      assert admitted("ehos-addresses", manifest, dir) == {:denied, @policy}, why
    end
  end

  # D-EI: the role ei is served at `ei.ehos.localhost`, as the MCP server at its own name. These fail
  # until the pin of ehos_platform is a release whose `local-ca.yaml` admits this name: the policy
  # of a release before it knows the name of the MCP server alone.
  test "ehos-addresses is certified for the role ei's name, with no environment's label",
       %{tmp_dir: dir} do
    assert admitted("ehos-addresses", certificate(["ei.ehos.localhost"]), dir) == :allowed
  end

  test "ehos-addresses is refused the role ei's name with an environment's label or beside another name",
       %{name: name, tmp_dir: dir} do
    for {manifest, why} <- [
          {labelled(certificate(["ei.ehos.localhost"]), name), "an environment's label"},
          {certificate(["ei.ehos.localhost", "ehos.localhost"]), "the console's name beside it"},
          {certificate(["ei.ehos.localhost", "mcp.ehos.localhost"]),
           "the MCP server's name beside it"},
          {certificate(["ei.ehos.localhost", "ledger.#{name}.ehos.localhost"]),
           "an environment's name beside it"}
        ] do
      assert admitted("ehos-addresses", manifest, dir) == {:denied, @policy}, why
    end
  end

  test "ehos-addresses is refused another environment's names, the console's, and any without its label",
       %{name: name, tmp_dir: dir} do
    for {manifest, why} <- [
          {labelled(certificate(["ledger.staging.ehos.localhost"]), name),
           "another environment's"},
          {labelled(certificate(["ehos.localhost"]), name), "the console's name"},
          {labelled(certificate(["a.ledger.#{name}.ehos.localhost"]), name),
           "a name deeper than one label"},
          {certificate(["ledger.#{name}.ehos.localhost"]), "no environment's label"},
          {labelled(certificate(["ledger.#{name}.ehos.localhost"]), "#{name}.ehos"),
           "a label that is not a DNS label"},
          {labelled(certificate(["ledger.#{name}.ehos.localhost"], %{"isCA" => true}), name),
           "a CA"},
          {labelled(
             certificate(["ledger.#{name}.ehos.localhost"], %{"ipAddresses" => ["10.0.0.1"]}),
             name
           ), "an IP address"},
          {labelled(
             certificate(["ledger.#{name}.ehos.localhost"], %{"commonName" => "ehos.localhost"}),
             name
           ), "the console's name as its common name"},
          {labelled(
             certificate(["ledger.#{name}.ehos.localhost"], %{
               "literalSubject" => "CN=ehos.localhost"
             }),
             name
           ), "a literal subject"},
          {labelled(
             certificate(["ledger.#{name}.ehos.localhost"], %{
               "subject" => %{"organizations" => ["EmpoweredHouse"]}
             }),
             name
           ), "a subject"},
          {labelled(
             certificate(["ledger.#{name}.ehos.localhost"], %{"usages" => ["client auth"]}),
             name
           ), "client authentication"}
        ] do
      assert admitted("ehos-addresses", manifest, dir) == {:denied, @policy}, why
    end
  end

  # cert-manager's roles let whoever may edit a namespace create a request, and its approver
  # approves every one; its CSR could name anything under ehos.localhost.
  test "a request to the local CA is refused from anyone but cert-manager's controller", %{
    managed: managed,
    tmp_dir: dir
  } do
    request = %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "CertificateRequest",
      "metadata" => %{"name" => "cluster-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "request" => Base.encode64(signing_request(dir)),
        "issuerRef" => %{
          "name" => "ehos-local-ca",
          "kind" => "ClusterIssuer",
          "group" => "cert-manager.io"
        },
        "usages" => ["server auth"]
      }
    }

    for ns <- [managed, namespace()] do
      assert admitted(ns, request, dir) == {:denied, @policy}, ns
    end

    # Its CSR is fixed when it is made: a label written on cert-manager's own is not refused.
    [existing | _] =
      kubectl!(["-n", namespace(), "get", "certificaterequest", "-o", "name"])
      |> String.split("\n", trim: true)
      |> Enum.filter(&String.starts_with?(&1, "certificaterequest"))

    assert {_output, 0} =
             kubectl([
               "-n",
               namespace(),
               "label",
               existing,
               "cluster-test=yes",
               "--dry-run=server"
             ])
  end

  test "ehos-system is certified for the console's name, and nothing else", %{tmp_dir: dir} do
    assert admitted(namespace(), certificate(["ehos.localhost"]), dir) == :allowed

    assert admitted(namespace(), certificate(["ledger.production.ehos.localhost"]), dir) ==
             {:denied, @policy}
  end

  test "any other namespace is certified for nothing, and so is a signing request", %{
    name: name,
    tmp_dir: dir
  } do
    assert admitted("default", certificate(["ledger.#{name}.ehos.localhost"]), dir) ==
             {:denied, @policy}

    csr = %{
      "apiVersion" => "certificates.k8s.io/v1",
      "kind" => "CertificateSigningRequest",
      "metadata" => %{"name" => "cluster-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "request" => Base.encode64(signing_request(dir)),
        "signerName" => "clusterissuers.cert-manager.io/ehos-local-ca",
        "usages" => ["server auth"]
      }
    }

    assert admitted("default", csr, dir) == {:denied, @policy}
  end
end

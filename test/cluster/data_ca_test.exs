defmodule Ehos.Cluster.DataCaTest do
  # D-59: cert-manager issues each instance's server certificate from a CA kept outside ehos-data,
  # trust-manager copies that CA's certificate, and EHOS's, into every environment's namespace,
  # and nobody else is issued a certificate from it.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-59"
  @moduletag timeout: :timer.minutes(3)

  @data "ehos-data"
  @instance "shared"
  @policy "ehos-data-ca"

  setup_all do
    # Every environment's namespace gets the copies; this one is the operator's, as one is.
    dir = Path.join(System.tmp_dir!(), "ehos-data-ca-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    name = "cluster-test-ca-#{System.unique_integer([:positive])}"
    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    %{env_namespace: "ehos-env-#{name}"}
  end

  defp config_map(ns, name) do
    await("#{ns} got no #{name}", 60, fn ->
      case kubectl(["-n", ns, "get", "configmap", name, "-o", "json"]) do
        {output, 0} -> output |> json() |> Map.get("data")
        _missing -> nil
      end
    end)
  end

  test "an environment's namespace gets the data CA's certificate, and EHOS's, and no key", %{
    env_namespace: ns
  } do
    data_ca = config_map(ns, "ehos-data-ca")
    assert Map.keys(data_ca) == ["ca.crt"]
    assert data_ca["ca.crt"] =~ "-----BEGIN CERTIFICATE-----"
    refute data_ca["ca.crt"] =~ "PRIVATE KEY"

    assert Map.keys(config_map(ns, "ehos-ca")) == ["ca.crt"]

    # The data CA's key is where cert-manager keeps it, and not in ehos-data.
    assert {_output, 0} = kubectl(["-n", "cert-manager", "get", "secret", "ehos-data-ca"])
    assert {_output, status} = kubectl(["-n", @data, "get", "secret", "ehos-data-ca"])
    assert status != 0
  end

  test "the instance's certificate verifies against the copy, for its Service's full name, and not against another CA",
       %{env_namespace: ns} do
    data_ca = config_map(ns, "ehos-data-ca")["ca.crt"]
    other_ca = File.read!(ca_file())

    # Past the TLS handshake, the wrong password is what refuses: the certificate verified.
    assert verify(data_ca, "#{@instance}-rw.#{@data}.svc") =~ "password authentication failed"

    assert verify(data_ca, "#{@instance}-rw.#{@data}.svc.cluster.local") =~
             "password authentication failed"

    assert verify(other_ca, "#{@instance}-rw.#{@data}.svc") =~ "certificate verify failed"

    # CloudNativePG serves this certificate, and keeps its own client CA apart.
    certificates =
      kubectl!([
        "-n",
        @data,
        "get",
        "cluster",
        @instance,
        "-o",
        "jsonpath={.status.certificates}"
      ])
      |> last_line()
      |> Jason.decode!()

    assert certificates["serverCASecret"] == "#{@instance}-server"
    assert certificates["clientCASecret"] == "#{@instance}-ca"
  end

  # From inside the instance's pod, which has psql: the CA arrives on stdin.
  defp verify(ca, host) do
    script =
      "cat > /controller/ehos-test-ca.crt && PGPASSWORD=not-the-password PGCONNECT_TIMEOUT=5 psql " <>
        "'host=#{host} user=someone dbname=apps sslmode=verify-full " <>
        "sslrootcert=/controller/ehos-test-ca.crt' -tAc 'SELECT 1'; rm -f /controller/ehos-test-ca.crt"

    {output, _status} =
      System.cmd(
        "sh",
        [
          "-c",
          "printf '%s' \"$CA\" | kubectl --context #{Cluster.context(cluster())} -n #{@data} " <>
            "exec -i #{@instance}-1 -c postgres -- sh -c \"$SCRIPT\""
        ],
        env: [{"CA", ca}, {"SCRIPT", script}],
        stderr_to_stdout: true
      )

    output
  end

  test "nobody outside ehos-data is issued a certificate from the data CA", %{tmp_dir: dir} do
    for {kind, spec} <- [
          {"Certificate", %{"secretName" => "x", "dnsNames" => ["#{@instance}-rw.#{@data}.svc"]}},
          {"CertificateRequest", %{"request" => Base.encode64("not a request")}}
        ],
        issuer <- [
          %{"name" => "ehos-data", "kind" => "ClusterIssuer"},
          %{"name" => "ehos-data", "kind" => "ClusterIssuer", "group" => "cert-manager.io"},
          # cert-manager reads an empty group as its own.
          %{"name" => "ehos-data", "kind" => "ClusterIssuer", "group" => ""}
        ] do
      manifest = certificate(kind, Map.put(spec, "issuerRef", issuer))
      assert create_as_admin("default", manifest, dir) =~ @policy, "a #{kind} was admitted"
    end

    csr = %{
      "apiVersion" => "certificates.k8s.io/v1",
      "kind" => "CertificateSigningRequest",
      "metadata" => %{"name" => "cluster-test-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "signerName" => "clusterissuers.cert-manager.io/ehos-data",
        "request" => Base.encode64(signing_request()),
        "usages" => ["server auth"]
      }
    }

    assert create_as_admin(nil, csr, dir) =~ @policy

    # ehos-data's own, and another issuer's anywhere, are not the policy's.
    ours =
      certificate("Certificate", %{
        "secretName" => "x",
        "dnsNames" => ["x"],
        "issuerRef" => %{"name" => "ehos-data", "kind" => "ClusterIssuer"}
      })

    refute create_as_admin(@data, ours, dir) =~ @policy

    theirs =
      certificate("Certificate", %{
        "secretName" => "x",
        "dnsNames" => ["x"],
        "issuerRef" => %{"name" => "ehos-data"}
      })

    refute create_as_admin("default", theirs, dir) =~ @policy
  end

  # D-206 (#1931): the NATS server's certificate is the one the data CA issues outside ehos-data,
  # under its own name; another in ehos-system is refused.
  test "in ehos-system, only the NATS server's certificate is issued from the data CA", %{
    tmp_dir: dir
  } do
    issued = %{
      "secretName" => "x",
      "dnsNames" => ["ehos-nats"],
      "issuerRef" => %{"name" => "ehos-data", "kind" => "ClusterIssuer"}
    }

    assert create_as_admin(namespace(), certificate("Certificate", issued), dir) =~ @policy

    nats = put_in(certificate("Certificate", issued), ["metadata", "name"], "ehos-nats")
    refute create_as_admin(namespace(), nats, dir) =~ @policy
  end

  # A real request, since the API server reads it before any policy does; its key is thrown away.
  defp signing_request do
    {pem, 0} =
      System.cmd("openssl", [
        "req",
        "-new",
        "-newkey",
        "rsa:2048",
        "-nodes",
        "-subj",
        "/CN=#{@instance}-rw.#{@data}.svc",
        "-keyout",
        "/dev/null"
      ])

    pem
  end

  defp certificate(kind, spec) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => kind,
      "metadata" => %{"name" => "cluster-test-#{System.unique_integer([:positive])}"},
      "spec" => spec
    }
  end

  defp create_as_admin(ns, manifest, dir) do
    namespace = if ns, do: ["-n", ns], else: []

    {output, _status} =
      kubectl(namespace ++ ["create", "--dry-run=server", "-f", write!(manifest, dir)])

    output
  end

  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end
end

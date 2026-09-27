defmodule Ehos.Cluster.TlsTest do
  # D-45: EHOS answers at https://ehos.localhost, on this machine and inside the cluster, with a
  # certificate only the cluster's CA vouches for.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-45"
  # Room for the two pods' waits below, so a stuck pod is reported by kubectl, not by ExUnit.
  @moduletag timeout: 300_000

  # A small image with curl, pinned by digest like every image the cluster runs.
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"
  @jwks "https://ehos.localhost/.well-known/jwks.json"

  test "the console's certificate verifies for ehos.localhost against the cluster's CA" do
    response = get("/.well-known/jwks.json")

    assert response.status == 200
    assert [_ | _] = response.body["keys"]
  end

  test "without the cluster's CA the certificate is refused" do
    assert {:error, %Req.TransportError{reason: {:tls_alert, {:unknown_ca, _message}}}} =
             request("/.well-known/jwks.json", ca: false)
  end

  test "a pod in another namespace reaches EHOS at the same URL, and trusts it only with the CA" do
    namespace = "ehos-tls-check-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", namespace])
    on_exit(fn -> kubectl(["delete", "namespace", namespace, "--wait=false"]) end)

    # Only the certificate, as an application gets it: a ConfigMap in its own namespace.
    kubectl!([
      "-n",
      namespace,
      "create",
      "configmap",
      "ehos-ca",
      "--from-file=ca.crt=#{ca_file()}"
    ])

    with_ca = curl_pod(namespace, "with-ca", ["--cacert", "/etc/ehos/ca.crt", @jwks])
    without_ca = curl_pod(namespace, "without-ca", [@jwks])

    traefik =
      kubectl!([
        "-n",
        "kube-system",
        "get",
        "service",
        "traefik",
        "-o",
        "jsonpath={.spec.clusterIP}"
      ])

    # The pod's own resolver finds ehos.localhost at Traefik, and EHOS answers there.
    assert {0, "resolved " <> ^traefik, body} = outcome(namespace, with_ca)
    assert %{"keys" => [_ | _]} = Jason.decode!(body)

    # curl's exit status 60: the peer's certificate could not be verified.
    assert {60, "resolved " <> ^traefik, output} = outcome(namespace, without_ca)
    assert output =~ "unable to get local issuer certificate"
  end

  test "the session cookie is Secure, since the public address is HTTPS" do
    response = get("/people/log-in")

    assert [cookie | _] = Req.Response.get_header(response, "set-cookie")
    assert cookie =~ "_ehos_key="
    assert cookie =~ ~r/;\s*secure/i
    assert Req.Response.get_header(response, "strict-transport-security") != []
  end

  test "plain HTTP inside the cluster is only redirected to HTTPS" do
    namespace = "ehos-http-check-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", namespace])
    on_exit(fn -> kubectl(["delete", "namespace", namespace, "--wait=false"]) end)

    kubectl!([
      "-n",
      namespace,
      "create",
      "configmap",
      "ehos-ca",
      "--from-file=ca.crt=#{ca_file()}"
    ])

    # Traefik also serves the Ingress on port 80, which a pod can reach.
    probe =
      curl_pod(namespace, "over-http", [
        "--output",
        "/dev/null",
        "--write-out",
        "%{http_code} %{redirect_url}\\n",
        "--dump-header",
        "/dev/stdout",
        "http://ehos.localhost/people/log-in"
      ])

    assert {0, "resolved " <> _ip, output} = outcome(namespace, probe)
    assert output =~ "301 https://ehos.localhost/people/log-in"
    refute output =~ ~r/set-cookie/i
  end

  # `eval` reads config/runtime.exs as the server does; `rpc` would need distribution, which the
  # release does not start.
  test "EHOS names https://ehos.localhost as the issuer of the credentials it signs" do
    pod =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component=governance",
        "-o",
        "jsonpath={.items[0].metadata.name}"
      ])

    output =
      kubectl!([
        "-n",
        namespace(),
        "exec",
        pod,
        "-c",
        "governance",
        "--",
        "bin/ehos",
        "eval",
        "IO.puts(Ehos.Credentials.issuer())"
      ])

    # kubectl!/1 merges stderr, where the VM may warn; the value is the last line.
    assert output |> String.split("\n", trim: true) |> List.last() == "https://ehos.localhost"
  end

  defp curl_pod(namespace, name, args) do
    pod = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => name, "namespace" => namespace},
      "spec" => %{
        "restartPolicy" => "Never",
        "securityContext" => %{
          "runAsNonRoot" => true,
          # The image's `curl_user`: named in the image, so the kubelet needs the number to check it.
          "runAsUser" => 100,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "curl",
            "image" => @curl,
            # curl resolves `*.localhost` to loopback itself, without asking DNS (RFC 6761), so
            # the name is resolved first by the pod's system resolver, as an application's runtime
            # resolves it, and curl is sent to that address under the name.
            "command" => [
              "sh",
              "-c",
              ~S"""
              ip=$(getent hosts ehos.localhost | cut -d " " -f 1)
              echo "resolved $ip"
              exec curl --silent --show-error --fail --max-time 10 \
                --connect-to "ehos.localhost:443:$ip:443" \
                --connect-to "ehos.localhost:80:$ip:80" "$@"
              """,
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
        "volumes" => [%{"name" => "ca", "configMap" => %{"name" => "ehos-ca"}}]
      }
    }

    # Not under the test's tmp_dir: its name has a comma, and `kubectl -f` splits paths on commas.
    path = Path.join(System.tmp_dir!(), "#{namespace}-#{name}.json")
    File.write!(path, Jason.encode!(pod))
    on_exit(fn -> File.rm(path) end)
    kubectl!(["apply", "-f", path])
    name
  end

  # Waits until the pod has finished, then returns curl's exit status, the address the name
  # resolved to, and what curl printed.
  defp outcome(namespace, pod) do
    kubectl!([
      "-n",
      namespace,
      "wait",
      "pod/#{pod}",
      "--for=jsonpath={.status.containerStatuses[0].state.terminated.reason}",
      "--timeout=2m"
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

    logs = kubectl!(["-n", namespace, "logs", pod])

    case String.split(logs, "\n", parts: 2) do
      [resolved, output] -> {String.to_integer(status), resolved, output}
      _one_line -> flunk("pod #{pod} exited #{status} without resolving ehos.localhost:\n#{logs}")
    end
  end
end

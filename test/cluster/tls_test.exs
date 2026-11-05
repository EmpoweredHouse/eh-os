defmodule Ehos.Cluster.TlsTest do
  # D-45: EHOS answers at https://ehos.localhost, on this machine and inside the cluster, with a
  # certificate only the cluster's CA vouches for; since D-117 the governance plane ends its TLS.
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
        "ehos-ingress",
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

  # D-158 (#1195): the __Host- prefix, so another site under the same parent domain cannot set it.
  test "the session cookie is Secure and __Host-, since the public address is HTTPS" do
    response = get("/people/log-in")

    assert [cookie | _] = Req.Response.get_header(response, "set-cookie")
    assert cookie =~ ~r/\A__Host-ehos_key=/
    assert cookie =~ ~r/;\s*secure/i
    assert cookie =~ ~r/;\s*path=\/(;|\z)/i
    refute cookie =~ ~r/;\s*domain=/i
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

  describe "the governance plane ends the console's TLS itself (D-117)" do
    @describetag evidence: "D-117"

    # A handshake with this machine's port 443, as a browser makes one: the certificate served and
    # the protocol chosen for it.
    defp handshake do
      {:ok, socket} =
        :ssl.connect(~c"127.0.0.1", cluster().https_port,
          verify: :verify_peer,
          cacertfile: String.to_charlist(ca_file()),
          server_name_indication: ~c"ehos.localhost",
          customize_hostname_check: [
            match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
          ],
          alpn_advertised_protocols: ["h2", "http/1.1"]
        )

      {:ok, certificate} = :ssl.peercert(socket)
      protocol = :ssl.negotiated_protocol(socket)
      :ssl.close(socket)
      {certificate, protocol}
    end

    # Traefik, ending TLS, offers HTTP/2 on its TLS entrypoint; the governance plane serves
    # HTTP/1.1 alone (config/config.exs). The protocol chosen says who ended the handshake.
    test "the console's address is passed through to it, not ended at the ingress controller" do
      assert {_certificate, {:ok, "http/1.1"}} = handshake()

      # D-117 (#846): in the ingress controller's namespace, which it reads, and nothing left in
      # EHOS's, which it will not, but the HSTS middleware addresses made before 0.17.0 name until
      # the operator renames it (until D-117's step 5).
      route =
        kubectl!([
          "-n",
          "ehos-ingress",
          "get",
          "ingressroutetcp",
          "ehos-governance",
          "-o",
          "json"
        ])
        |> Jason.decode!()

      assert route["spec"]["tls"] == %{"passthrough" => true}

      assert kubectl!([
               "-n",
               namespace(),
               "get",
               "ingressroutetcp,ingressroute,middleware",
               "-o",
               "name"
             ])
             |> String.split("\n", trim: true) ==
               ["middleware.traefik.io/ehos-application-hsts"]

      ingresses = kubectl!(["get", "ingress", "-A", "-o", "json"]) |> Jason.decode!()

      refute Enum.any?(ingresses["items"], fn ingress ->
               Enum.any?(
                 ingress["spec"]["tls"] || [],
                 &(&1["secretName"] == "ehos-governance-tls")
               )
             end),
             "an Ingress still serves the console's certificate"
    end

    # Only port 443 is published on this machine; inside the cluster Traefik also serves port 80.
    test "plain HTTP is redirected whatever X-Forwarded-Proto claims" do
      namespace = "ehos-forwarded-check-#{System.unique_integer([:positive])}"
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

      probe =
        curl_pod(namespace, "claims-https", [
          "--output",
          "/dev/null",
          "--write-out",
          "%{http_code} %{redirect_url}\\n",
          "--header",
          "X-Forwarded-Proto: https",
          "http://ehos.localhost/people/log-in"
        ])

      assert {0, "resolved " <> _ip, output} = outcome(namespace, probe)
      assert output =~ "301 https://ehos.localhost/people/log-in"
    end

    # cert-manager issues the certificate again into the Secret it is made to fill; the kubelet
    # updates the pod's copy within its sync period, and the server reads it within a minute.
    @tag timeout: :timer.minutes(6)
    test "a renewed certificate is served without the governance plane restarting" do
      {before, _protocol} = handshake()
      pods = governance_pods()

      kubectl!(["-n", namespace(), "delete", "secret", "ehos-governance-tls"])

      await("the renewed certificate was not served", 240, fn ->
        match?({served, _} when served != before, handshake())
      end)

      assert governance_pods() == pods
    end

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
  end

  # `eval` reads config/runtime.exs as the server does; `rpc` would need distribution, which the
  # release does not start.
  test "EHOS names https://ehos.localhost as the issuer of the credentials it signs" do
    pod =
      kubectl_stdout!([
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
      kubectl_stdout!([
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

    # The VM may log before it; the value is the last line.
    assert last_line(output) == "https://ehos.localhost"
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

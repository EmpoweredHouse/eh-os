defmodule Ehos.Cluster.TlsTest do
  # D-45: EHOS answers at https://ehos.localhost, on this machine and inside the cluster, with a
  # certificate only the cluster's CA vouches for; since D-117 the governance plane ends its TLS.
  use Ehos.ClusterCase, async: true

  alias Ehos.ClusterBrowser
  alias Ehos.Dev.Cluster

  @moduletag evidence: "D-45"
  # Room for the two pods' waits below, so a stuck pod is reported by kubectl, not by ExUnit.
  @moduletag timeout: 300_000

  # A small image with curl, pinned by digest like every image the cluster runs.
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"
  @jwks "https://ehos.localhost/.well-known/jwks.json"
  @remembered "__Host-ehos_web_person_remember_me"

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
      kubectl_stdout!([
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

  # #1200: a browser accepts the __Host- prefix only on a Secure cookie without a Domain at the path
  # /, and deletes one only by a cookie with the same attributes. Without them "Remember me" would
  # stop working in every browser. Nothing here prints the link or a cookie, and the assertions
  # read a cookie's attributes alone, never its value: a failure message can reach CI's log.
  @tag evidence: "D-158"
  test "the cookie that remembers a person is Secure and __Host-, and signing out deletes it" do
    host = Cluster.host()

    # unique_integer starts again in each VM: the time keeps a rerun on a cluster that keeps its data
    # from inviting a person who already joined, which is refused.
    email =
      "remembered-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@tls.test"

    "/people/log-in/" <> token = link = sign_in_link!(email)

    {jar, page} = ClusterBrowser.navigate(%{}, "https://#{host}#{link}")
    if page.status != 200, do: flunk("the sign-in link's page answered #{page.status}")

    {jar, signed_in} =
      ClusterBrowser.post_form(jar, host, "/people/log-in?_action=confirmed", [
        {"_csrf_token", ClusterBrowser.csrf!(page, "the sign-in page")},
        {"person[token]", token},
        {"person[remember_me]", "true"}
      ])

    if signed_in.status != 302, do: flunk("signing in answered #{signed_in.status}")

    remembered = attributes!(signed_in, @remembered)
    assert "secure" in remembered
    assert "path=/" in remembered
    refute Enum.any?(remembered, &String.starts_with?(&1, "domain="))

    # The 14 days PersonAuth keeps a person signed in, so the browser keeps the cookie past the session.
    assert "max-age=#{14 * 24 * 60 * 60}" in remembered

    {jar, settings} = ClusterBrowser.navigate(jar, "https://#{host}/people/settings")
    if settings.status != 200, do: flunk("the settings page answered #{settings.status}")

    {_jar, signed_out} =
      ClusterBrowser.post_form(jar, host, "/people/log-out", [
        {"_method", "delete"},
        {"_csrf_token", ClusterBrowser.csrf!(settings, "the settings page")}
      ])

    if signed_out.status != 302, do: flunk("signing out answered #{signed_out.status}")

    forgotten = attributes!(signed_out, @remembered)
    assert "max-age=0" in forgotten
    assert "secure" in forgotten
    assert "path=/" in forgotten
    refute Enum.any?(forgotten, &String.starts_with?(&1, "domain="))
  end

  # A person with no role, invited as the console does when it sends no mail: the path of their
  # one-time sign-in link, a credential that the test never prints.
  defp sign_in_link!(email) do
    case governance_eval!("test/support/cluster/browser_sign_in.exs", "BROWSER_SIGN_IN",
           action: "person",
           email: email,
           roles: [],
           environment_id: nil,
           application_ids: %{}
         ) do
      %{"sign_in" => "/people/log-in/" <> _token = link} -> link
      _other -> flunk("browser_sign_in.exs printed no sign-in link")
    end
  end

  # The attributes of the one Set-Cookie header that sets `name`, in lowercase, without the cookie's
  # value.
  defp attributes!(response, name) do
    case for(
           header <- Req.Response.get_header(response, "set-cookie"),
           String.starts_with?(header, name <> "="),
           do: header
         ) do
      [header] ->
        [_pair | attributes] = String.split(header, ";")
        Enum.map(attributes, &(&1 |> String.trim() |> String.downcase()))

      _other ->
        flunk("the response did not set #{name} once")
    end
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
        kubectl_stdout!([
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

      assert kubectl_stdout!([
               "-n",
               namespace(),
               "get",
               "ingressroutetcp,ingressroute,middleware",
               "-o",
               "name"
             ])
             |> String.split("\n", trim: true) ==
               ["middleware.traefik.io/ehos-application-hsts"]

      ingresses = kubectl_stdout!(["get", "ingress", "-A", "-o", "json"]) |> Jason.decode!()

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
            # resolves it, and curl is sent to that address under the name. curl's errors go to
            # stdout too: the log interleaves stdout and stderr in the order the container runtime
            # read them, and one stream keeps the order they were written in, the `resolved` line
            # first (#1753).
            "command" => [
              "sh",
              "-c",
              ~S"""
              ip=$(getent hosts ehos.localhost | cut -d " " -f 1)
              echo "resolved $ip"
              exec curl --silent --show-error --fail --max-time 10 \
                --connect-to "ehos.localhost:443:$ip:443" \
                --connect-to "ehos.localhost:80:$ip:80" "$@" 2>&1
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

    # Without kubectl's own warnings, which String.to_integer/1 below would not parse.
    status =
      kubectl_stdout!([
        "-n",
        namespace,
        "get",
        "pod",
        pod,
        "-o",
        "jsonpath={.status.containerStatuses[0].state.terminated.exitCode}"
      ])

    # Without kubectl's own warnings, which would come before the pod's first line.
    logs = kubectl_stdout!(["-n", namespace, "logs", pod])

    case String.split(logs, "\n", parts: 2) do
      [resolved, output] -> {String.to_integer(status), resolved, output}
      _one_line -> flunk("pod #{pod} exited #{status} without resolving ehos.localhost:\n#{logs}")
    end
  end
end

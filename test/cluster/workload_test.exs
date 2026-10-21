defmodule Ehos.Cluster.WorkloadTest do
  # D-55, D-56, D-62: from an EhosDeployment the governance plane writes, the operator makes the
  # workload pinned to its digest, a Service per entry, and a route per public one, whose address
  # gets a certificate of its own from the local CA and resolves to the ingress controller inside
  # the cluster; deleting the deployment takes them away. D-117: each address is in
  # ehos-addresses, an external name for the entry's Service and a route to it (#828).
  #
  # The image is EHOS's own, by digest, which the cluster already holds: what runs is not the
  # subject here, what the operator makes is. The first client application is deployed and called
  # by the closing test (step 6c).
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-workload-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    environment = "cluster-test-wl-#{System.unique_integer([:positive])}"
    application = "probe"
    env_namespace = "ehos-env-#{environment}"
    governance = service_account("governance")

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    deployment = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{application}-#{environment}"},
      "spec" => %{
        "application" => application,
        "environment" => environment,
        "image" => image,
        "serves" => [
          %{"name" => "web", "port" => 4000, "public" => true},
          %{"name" => "admin", "port" => 4002, "public" => false}
        ],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        # D-69: as the governance plane writes it for a manifest that declares sign_in.
        "signIn" => %{"applications" => ["pages"]}
      }
    }

    on_exit(fn ->
      kubectl([
        "-n",
        namespace(),
        "delete",
        "ehosdeployment",
        "#{application}-#{environment}",
        "--ignore-not-found",
        "--wait=false"
      ])

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{env_namespace} was not made", 60, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", env_namespace]))
    end)

    kubectl!(["--as", governance, "-n", namespace(), "apply", "-f", write!(deployment, dir)])

    await("the operator did not apply the workload", 90, fn ->
      match?({_output, 0}, kubectl(["-n", env_namespace, "get", "deployment", application]))
    end)

    %{
      environment: environment,
      application: application,
      env_namespace: env_namespace,
      image: image,
      host: "#{application}.#{environment}.ehos.localhost",
      dir: dir
    }
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()

  test "the workload runs the spec's image by digest, a Service per entry, a route per public one",
       %{
         env_namespace: ns,
         environment: environment,
         application: application,
         image: image,
         host: host
       } do
    deployment = json!(["-n", ns, "get", "deployment", application, "-o", "json"])
    [container] = deployment["spec"]["template"]["spec"]["containers"]

    assert container["image"] == image
    assert image =~ ~r/@sha256:[a-f0-9]{64}$/
    assert deployment["spec"]["strategy"]["rollingUpdate"]["maxUnavailable"] == 0

    services =
      json!([
        "-n",
        ns,
        "get",
        "service",
        "-l",
        "ehos.empowered.house/application=#{application}",
        "-o",
        "json"
      ])

    assert services["items"] |> Enum.map(& &1["metadata"]["name"]) |> Enum.sort() ==
             ["probe", "probe-admin"]

    # None in the environment's namespace: every address is in ehos-addresses.
    assert json!(["-n", ns, "get", "ingress", "-o", "json"])["items"] == []

    assert [ingress] = addresses("ingress", environment, application)["items"]
    name = ingress["metadata"]["name"]
    assert [%{"host" => ^host}] = ingress["spec"]["rules"]
    assert ingress["spec"]["tls"] == [%{"hosts" => [host], "secretName" => "ehos-tls-" <> name}]
    assert ingress["metadata"]["labels"]["ehos.empowered.house/host"] == "probe"

    assert [%{"metadata" => %{"name" => ^name}, "spec" => spec}] =
             addresses("service", environment, application)["items"]

    assert spec["type"] == "ExternalName"
    assert spec["externalName"] == "probe.#{ns}.svc.cluster.local"
  end

  defp addresses(kind, environment, application) do
    json!([
      "-n",
      "ehos-addresses",
      "get",
      kind,
      "-l",
      "ehos.empowered.house/environment=#{environment},ehos.empowered.house/application=#{application}",
      "-o",
      "json"
    ])
  end

  # D-64, D-68, D-69: its spec has signIn, so it is a client of sign-in. The status
  # the governance plane reads keeps the public half (the CRD declares it, so the API server does
  # not prune it), and the governance plane may not read the Secret that holds the private one.
  @tag evidence: "D-68"
  test "a workload that signs people in has a client key, its public half in the status, its Secret not the governance plane's",
       %{env_namespace: ns, application: application, environment: environment} do
    governance = service_account("governance")
    name = "#{application}-#{environment}"

    status =
      await("the status reports no client key", 60, fn ->
        status =
          json!([
            "--as",
            governance,
            "-n",
            namespace(),
            "get",
            "ehosdeployment",
            name,
            "-o",
            "json"
          ])["status"]

        status["clientKey"] && status
      end)

    secret = json!(["-n", ns, "get", "secret", "ehos-sign-in-key-#{application}", "-o", "json"])
    private = secret["data"]["client.jwk"] |> Base.decode64!() |> Jason.decode!()

    assert status["clientKey"] == Map.delete(private, "d")
    assert %{"kty" => "OKP", "crv" => "Ed25519", "use" => "sig", "alg" => "Ed25519"} = private

    refute can_i?(governance, "get", "secrets", ns)
    refute can_i?(governance, "list", "secrets", ns)

    deployment = json!(["-n", ns, "get", "deployment", application, "-o", "json"])
    [container] = deployment["spec"]["template"]["spec"]["containers"]
    variables = Map.new(container["env"], &{&1["name"], &1["value"]})

    assert variables["EHOS_CLIENT_ID"] == "#{application}/#{environment}"
    assert variables["EHOS_CLIENT_KEY_FILE"] == "/etc/ehos/sign-in/client.jwk"

    # D-68: the other application its pages call, at the installation's domain.
    assert Jason.decode!(variables["EHOS_SIGN_IN_APPLICATIONS"]) == %{
             "pages" => "https://pages.#{environment}.ehos.localhost"
           }
  end

  @tag evidence: "D-62"
  test "the route's address has a certificate of its own from the local CA, which verifies", %{
    environment: environment,
    host: host
  } do
    # Any answer at all means the handshake verified the host's certificate against the CA: the
    # workload itself never becomes ready, so Traefik has no endpoint to send it to.
    assert {:ok, %Req.Response{}} = over_https(environment, host)
  end

  # #578: Traefik serves an Ingress on every entrypoint unless it names one. The route names the
  # TLS one alone, so plain HTTP to the address reaches only EHOS's redirect, and over HTTPS the
  # answer carries HSTS, Traefik's own 503 included, whatever the application sends.
  test "the route's address answers plain HTTP only with a redirect to HTTPS, and sends HSTS", %{
    environment: environment,
    host: host,
    dir: dir
  } do
    # Traefik has loaded the route first: until then the redirect answers for any name, and would
    # for a route still served on port 80 too.
    assert {:ok, %Req.Response{} = answer} = over_https(environment, host)
    assert Req.Response.get_header(answer, "strict-transport-security") == ["max-age=31536000"]

    request = "GET /form?next=1 HTTP/1.1\\r\\nHost: #{host}\\r\\nConnection: close\\r\\n\\r\\n"

    response =
      in_pod("default", "plain-http", dir, """
      exec 3<>/dev/tcp/$(getent ahostsv4 #{host} | head -1 | cut -d' ' -f1)/80
      printf '#{request}' >&3
      timeout 5 cat <&3
      """)

    # A container's log keeps the lines, not their carriage returns; kubectl's warnings may come
    # before them.
    assert [status | headers] =
             response
             |> String.split(["\r\n", "\n"])
             |> Enum.drop_while(&(not String.starts_with?(&1, "HTTP/")))

    assert status == "HTTP/1.1 301 Moved Permanently"
    assert "Location: https://#{host}/form?next=1" in headers
  end

  @tag evidence: "D-62"
  test "a pod resolves the route's address to the ingress controller", %{host: host, dir: dir} do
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
      |> last_line()

    assert resolve("default", host, dir) == traefik
    assert resolve("default", "ehos.localhost", dir) == traefik
    refute resolve("default", "evilehos.localhost", dir) == traefik
  end

  test "a deleted deployment takes its workload, Services and route with it", %{
    env_namespace: ns,
    application: application,
    environment: environment,
    dir: dir
  } do
    # Its own deployment, so the other tests keep theirs.
    other = "gone"

    manifest = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{other}-#{environment}"},
      "spec" =>
        kubectl!([
          "-n",
          namespace(),
          "get",
          "ehosdeployment",
          "#{application}-#{environment}",
          "-o",
          "json"
        ])
        |> Jason.decode!()
        |> Map.fetch!("spec")
        |> Map.put("application", other)
    }

    governance = service_account("governance")
    kubectl!(["--as", governance, "-n", namespace(), "apply", "-f", write!(manifest, dir)])

    await("the operator did not apply #{other}", 90, fn ->
      match?({_output, 0}, kubectl(["-n", ns, "get", "deployment", other]))
    end)

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "delete",
      "ehosdeployment",
      "#{other}-#{environment}",
      "--wait=false"
    ])

    await("#{other}'s objects were not removed", 60, fn ->
      Enum.all?(["deployment", "service", "ingress", "networkpolicy", "secret"], fn kind ->
        {output, 0} =
          kubectl([
            "-n",
            ns,
            "get",
            kind,
            "-l",
            "ehos.empowered.house/application=#{other}",
            "-o",
            "name"
          ])

        last_line(output) == "" and addresses(kind, environment, other)["items"] == []
      end)
    end)
  end

  # A GET of the route's address over HTTPS from this machine, once its certificate is issued in
  # ehos-addresses, with the route's labels. Traefik serves its own certificate for a moment after
  # the Secret appears, until it reads it.
  defp over_https(environment, host) do
    await("the certificate for #{host} was not issued", 90, fn ->
      match?(
        {"True" <> _, 0},
        kubectl([
          "-n",
          "ehos-addresses",
          "get",
          "certificate",
          "-l",
          "ehos.empowered.house/environment=#{environment},ehos.empowered.house/host=probe",
          "-o",
          ~s|jsonpath={.items[0].status.conditions[?(@.type=="Ready")].status}|
        ])
      )
    end)

    call = fn ->
      Req.get("https://127.0.0.1:#{cluster().https_port}/",
        headers: [host: host],
        connect_options: [hostname: host, transport_opts: [cacertfile: ca_file()]],
        retry: false,
        receive_timeout: 5_000
      )
    end

    # The first answer, or the last attempt's error when none answers.
    Enum.reduce_while(1..30, nil, fn attempt, _failed ->
      if attempt > 1, do: Process.sleep(1_000)

      case call.() do
        {:ok, _response} = answered -> {:halt, answered}
        failed -> {:cont, failed}
      end
    end)
  end

  # What `name` resolves to from a pod in `ns`, by the cluster's DNS: EHOS's own image has getent,
  # which asks DNS, where curl would resolve *.localhost to loopback itself.
  defp resolve(ns, name, dir) do
    in_pod(ns, "resolve", dir, "getent ahostsv4 #{name} | head -1 | cut -d' ' -f1; true")
    |> last_line()
  end

  # What `script` prints, run by bash in EHOS's own image, restricted, in a pod in `ns`.
  defp in_pod(ns, prefix, dir, script) do
    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    pod = "#{prefix}-#{System.unique_integer([:positive])}"

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod},
      "spec" => %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => prefix,
            "image" => image,
            "command" => ["bash", "-c", script],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    kubectl!(["-n", ns, "create", "-f", write!(manifest, dir)])

    await("#{pod} did not finish", 60, fn ->
      kubectl!(["-n", ns, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])
      |> last_line()
      |> Kernel.in(["Succeeded", "Failed"])
    end)

    output = kubectl!(["-n", ns, "logs", pod])
    _deleted = kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"])
    output
  end
end

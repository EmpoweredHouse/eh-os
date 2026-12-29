defmodule Ehos.Cluster.ApplicationEgressTest do
  # D-135 (#918): an application that names hosts outside the installation reaches them through a
  # proxy of its own in ehos-egress, and nothing else; another application in its environment
  # reaches neither them nor its proxy. Each connection is tried from a pod carrying the
  # application's workload's labels, made as the ReplicaSet controller makes the workload's, and
  # owned by something else so the workload does not adopt it.
  #
  # Async: its environment, deployments and their proxies are its own, written to the cluster
  # rather than made through the governance plane, so it takes none of an application's
  # environments (D-98); it stops nothing, and counts nothing outside them. Its one probe in
  # ehos-system is a pod of probe/6's, which priority_test.exs leaves out.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.Workload
  alias Ehos.Telemetry.Store

  @moduletag evidence: "D-135"
  @moduletag timeout: :timer.minutes(8)

  @egress "ehos-egress"
  @declared "example.com"
  # A declared name that resolves inside the installation, by a public wildcard DNS service, to the
  # ingress controller's pod, on the port it serves to anyone: admitted by name, it must still be
  # refused by the proxy's rule, which leaves the private ranges out (#894). A pod's own address,
  # not a Service's, since the rule judges the packet after the Service's translation.
  @inside_port 8443

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-app-egress-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    environment = "cluster-test-eg-#{System.unique_integer([:positive])}"
    env_namespace = "ehos-env-#{environment}"
    governance = service_account("governance")
    image = ehos_image()

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    on_exit(fn ->
      for application <- ["office", "leaving"] do
        kubectl([
          "-n",
          namespace(),
          "delete",
          "ehosdeployment",
          "#{application}-#{environment}",
          "--ignore-not-found",
          "--wait=false"
        ])
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{env_namespace} was not made", 60, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", env_namespace]))
    end)

    controller =
      pod_ip!("ehos-ingress", "app.kubernetes.io/instance=traefik-ehos-ingress")

    inside = String.replace(controller, ".", "-") <> ".sslip.io"

    hosts = [
      %{"host" => @declared, "port" => 443},
      %{"host" => inside, "port" => @inside_port},
      %{"host" => "kubernetes.default", "port" => 443}
    ]

    for {application, egress} <- [
          {"office", hosts},
          {"leaving", [%{"host" => @declared, "port" => 443}]}
        ] do
      kubectl!([
        "--as",
        governance,
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(deployment(application, environment, image, egress), dir)
      ])
    end

    for application <- ["office", "leaving"] do
      names = %{application: application, environment: environment}

      await("#{application}'s proxy did not become ready", 180, fn ->
        kubectl([
          "-n",
          @egress,
          "get",
          "deployment",
          Workload.proxy_name(names),
          "-o",
          "jsonpath={.status.readyReplicas}"
        ])
        |> then(fn {output, status} -> status == 0 and last_line(output) == "1" end)
      end)
    end

    %{
      environment: environment,
      env_namespace: env_namespace,
      dir: dir,
      inside: inside,
      controller: controller
    }
  end

  defp ehos_image do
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
  end

  # EHOS's own image as the application: what runs in it does not matter here, only what its pods
  # may reach, which the probes below try in its place.
  defp deployment(application, environment, image, egress) do
    spec = %{
      "application" => application,
      "environment" => environment,
      "image" => image,
      "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
    }

    %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{application}-#{environment}"},
      "spec" => if(egress, do: Map.put(spec, "egress", egress), else: spec)
    }
  end

  # A bash script run in a pod with `application`'s workload's labels in the environment.
  defp as_workload(context, application, script) do
    owner = "egress-test-owner-#{System.unique_integer([:positive])}"
    kubectl!(["-n", context.env_namespace, "create", "configmap", owner])

    uid =
      kubectl!([
        "-n",
        context.env_namespace,
        "get",
        "configmap",
        owner,
        "-o",
        "jsonpath={.metadata.uid}"
      ])
      |> last_line()

    labels = Workload.selector(%{application: application})

    output =
      probe(context.env_namespace, "", 0, context.dir, labels,
        as: replicaset_controller(),
        script: script,
        owner: %{
          "apiVersion" => "v1",
          "kind" => "ConfigMap",
          "name" => owner,
          "uid" => uid,
          "controller" => true
        }
      )

    kubectl(["-n", context.env_namespace, "delete", "configmap", owner, "--wait=false"])
    output
  end

  defp await_logged(context, application, words) do
    Enum.find_value(1..90, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)

      case logged(context, application, words) do
        [] -> nil
        lines -> lines
      end
    end) || flunk(redacted(unlogged(context, application, words)))
  end

  # Whether the proxy wrote no line, or the collector did not send it.
  defp unlogged(context, application, words) do
    name = Workload.proxy_name(%{application: application, environment: context.environment})
    {proxy, _} = kubectl(["-n", @egress, "logs", "deployment/#{name}", "--tail=20"])

    {collector, _} =
      kubectl(["-n", namespace(), "logs", "daemonset/ehos-telemetry-collector", "--tail=20"])

    "no line with #{words} reached #{application}'s logs after 90 tries; its proxy's last lines:\n" <>
      proxy <> "\nthe applications' collector's last lines:\n" <> collector
  end

  # The lines of `application` in the test's environment that hold `words`, as the governance plane
  # reads them: from the applications' tenant, narrowed to one stream.
  defp logged(context, application, words) do
    password =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "secret",
        "ehos-telemetry-store",
        "-o",
        "jsonpath={.data.governance-password}"
      ])
      |> last_line()
      |> Base.decode64!()

    stream = %{"ehos.application" => application, "ehos.environment" => context.environment}

    with_port_forward(namespace(), "service/ehos-telemetry-store-proxy", 8427, fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [
            query: words,
            limit: 10,
            extra_stream_filters: Store.stream_filter(stream)
          ],
          headers: [{"accountid", "1"}, {"projectid", "0"}],
          auth: {:basic, "governance:" <> password},
          decode_body: false,
          retry: false
        )

      body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
    end)
  end

  defp proxy(context, application),
    do: Workload.proxy_address(%{application: application, environment: context.environment})

  # A TLS handshake through `proxy` to `host:port`, asking for `name` (none with
  # `-noservername`), verified against the host's own certificate.
  defp hello(proxy, host, name, port \\ 443) do
    servername = if name, do: "-servername #{name}", else: "-noservername"

    "if timeout 10 openssl s_client -proxy #{proxy} -connect #{host}:#{port} #{servername} " <>
      "-verify_return_error < /dev/null > /dev/null 2>&1; then echo reached-#{host}-#{name}; " <>
      "else echo refused-#{host}-#{name}; fi\n"
  end

  # Whether the far end answered the handshake at all, its certificate trusted or not: a refusal by
  # the network, not by the certificate.
  defp answered(proxy, host, port) do
    "if timeout 10 openssl s_client -proxy #{proxy} -connect #{host}:#{port} -servername #{host} " <>
      "< /dev/null 2>/dev/null | grep -q 'BEGIN CERTIFICATE\\|Server certificate'; " <>
      "then echo answered-#{host}; else echo unanswered-#{host}; fi\n"
  end

  test "the workload is given its proxy's address, and the variables HTTP clients read",
       context do
    env =
      kubectl!([
        "-n",
        context.env_namespace,
        "get",
        "deployment",
        "office",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].env}"
      ])
      |> last_line()
      |> Jason.decode!()
      |> Map.new(&{&1["name"], &1["value"]})

    assert env["EHOS_EGRESS_PROXY"] == proxy(context, "office")
    assert env["HTTPS_PROXY"] == "http://" <> proxy(context, "office")
  end

  test "a named host is reached through the proxy, by its own name alone", context do
    proxy = proxy(context, "office")

    output =
      as_workload(
        context,
        "office",
        hello(proxy, @declared, @declared) <>
          hello(proxy, @declared, "www.iana.org") <>
          hello(proxy, @declared, nil) <>
          hello(proxy, "www.iana.org", "www.iana.org")
      )

    assert output =~ "reached-#{@declared}-#{@declared}"
    assert output =~ "refused-#{@declared}-www.iana.org"
    assert output =~ "refused-#{@declared}-\n"
    assert output =~ "refused-www.iana.org-www.iana.org"
  end

  test "a named host that resolves inside the installation is refused, and so is a two-label name",
       context do
    proxy = proxy(context, "office")

    # The control: the ingress controller's pod answers on that port, from a pod with no rule.
    assert probe(namespace(), context.controller, @inside_port, context.dir) =~ "reached"

    output =
      as_workload(
        context,
        "office",
        answered(proxy, context.inside, @inside_port) <>
          hello(proxy, "kubernetes.default", "kubernetes.default")
      )

    assert output =~ "unanswered-#{context.inside}"
    assert output =~ "refused-kubernetes.default-kubernetes.default"
  end

  # #1390: what the workload reached and was refused is in its application's logs, by the proxy's
  # labels, and in no other application's.
  @tag evidence: "D-94"
  test "a host reached and a host refused are in the application's own logs", context do
    id = System.unique_integer([:positive])
    {refused, inside} = {"refused-#{id}.example.com", "inside-#{id}.example.com"}
    proxy = proxy(context, "office")

    as_workload(
      context,
      "office",
      hello(proxy, @declared, @declared) <>
        hello(proxy, refused, refused) <> hello(proxy, @declared, inside)
    )

    assert [line] = await_logged(context, "office", ~s("#{refused}"))
    assert line["_msg"] =~ "TCP_DENIED/200 CONNECT #{refused}:443 sni="
    assert line["_msg"] =~ "to=-:-"
    assert line["k8s.namespace.name"] == @egress

    [reached | _more] = await_logged(context, "office", ~s("TCP_TUNNEL" "#{@declared}"))
    assert reached["_msg"] =~ ~r/CONNECT example\.com:443 .* to=[0-9.]+:443 sent=[1-9]/

    # A hello for another name inside a declared host's tunnel: the proxy ends it, and says so.
    assert [ended] = await_logged(context, "office", ~s("#{inside}"))
    assert ended["_msg"] =~ "CONNECT #{@declared}:443 sni=#{inside} tls=terminate "

    assert logged(context, "leaving", ~s("#{refused}")) == []
  end

  test "the workload reaches no public address directly", context do
    output =
      as_workload(
        context,
        "office",
        "if refused 1.1.1.1 443; then echo \"1.1.1.1:443 blocked after ${SECONDS} s\"; " <>
          "else echo reached; fi\n"
      )

    assert output =~ "blocked"
  end

  # Another application of the environment, by its workload's labels: its own deployment is not
  # needed, and two workloads are what an ephemeral environment's quota holds beside the probes.
  test "another application in the environment reaches no proxy but its own",
       context do
    [proxy_host, port] = String.split(proxy(context, "office"), ":")

    output =
      as_workload(
        context,
        "billing",
        "if refused #{proxy_host} #{port}; " <>
          "then echo \"#{proxy_host}:#{port} blocked after ${SECONDS} s\"; else echo reached; fi\n"
      )

    assert output =~ "blocked"
  end

  test "a deployment that stops naming hosts loses its proxy, and its workload the way to it",
       context do
    names = %{application: "leaving", environment: context.environment}
    governance = service_account("governance")

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(deployment("leaving", context.environment, ehos_image(), nil), context.dir)
    ])

    name = Workload.proxy_name(names)

    await("leaving's proxy was not removed", 120, fn ->
      Enum.all?(["deployment", "networkpolicy", "service", "configmap"], fn kind ->
        not match?({_output, 0}, kubectl(["-n", @egress, "get", kind, name]))
      end) and
        not match?(
          {_output, 0},
          kubectl(["-n", context.env_namespace, "get", "networkpolicy", "ehos-egress-leaving"])
        )
    end)
  end
end

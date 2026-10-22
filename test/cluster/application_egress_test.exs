defmodule Ehos.Cluster.ApplicationEgressTest do
  # D-135 (#918): an application that names hosts outside the installation reaches them through a
  # proxy of its own in ehos-egress, and nothing else; another application in its environment
  # reaches neither them nor its proxy. Each connection is tried from a pod carrying the
  # application's workload's labels, made as the ReplicaSet controller makes the workload's, and
  # owned by something else so the workload does not adopt it.
  use Ehos.ClusterCase, async: false

  alias Ehos.Operator.Workload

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
      kubectl!([
        "-n",
        "ehos-ingress",
        "get",
        "pod",
        "-l",
        "app.kubernetes.io/name=traefik",
        "-o",
        "jsonpath={.items[0].status.podIP}"
      ])
      |> last_line()

    assert controller =~ ~r/^\d+\.\d+\.\d+\.\d+$/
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

  test "the workload reaches no public address directly", context do
    output =
      as_workload(
        context,
        "office",
        "if timeout 3 bash -c '< /dev/tcp/1.1.1.1/443'; then echo reached; else echo blocked; fi\n"
      )

    assert output =~ "blocked"
  end

  # Another application of the environment, by its workload's labels: its own deployment is not
  # needed, and two workloads are what an ephemeral environment's quota holds beside the probes.
  test "another application in the environment reaches neither the proxy nor its hosts",
       context do
    [proxy_host, port] = String.split(proxy(context, "office"), ":")

    output =
      as_workload(
        context,
        "billing",
        "if timeout 3 bash -c '< /dev/tcp/#{proxy_host}/#{port}'; then echo reached; " <>
          "else echo blocked; fi\n"
      )

    assert output =~ "blocked"

    refute match?(
             {_output, 0},
             kubectl([
               "-n",
               @egress,
               "get",
               "deployment",
               Workload.proxy_name(%{application: "billing", environment: context.environment})
             ])
           )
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

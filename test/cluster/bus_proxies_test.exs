defmodule Ehos.Cluster.BusProxiesTest do
  # D-206 (#1969): the operator runs a bus proxy for each application that publishes or subscribes
  # in an environment, in ehos-bus, which connects to NATS with the user the operator issued it.
  # Its network rule: a workload reaches its own proxy, and neither another application's nor NATS;
  # a pod in another namespace, in ehos-egress, or in ehos-bus in another proxy's place reaches no
  # proxy. Its NATS user: one application's credential cannot publish on another's subjects, fetch
  # from another's consumer, get a message by its sequence, or list, create or delete a stream or a
  # consumer. What may be written in ehos-bus is the operator's admission's
  # (test/cluster/operator_bus_admission_test.exs).
  #
  # Async: its environment, deployments and their proxies are its own, written to the cluster
  # rather than made through the governance plane.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.{BusProxy, Workload}
  alias Ehos.Operator.Nats.Streams

  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(10)

  @bus "ehos-bus"
  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"

  # Run in the operator's container with `bin/ehos eval`: connects to NATS as billing's and office's
  # proxies' users, read from their configurations, tries what each may and may not, and prints
  # what each request was answered as one JSON object. A request NATS does not let the user send is
  # dropped, so it times out; one it lets through is answered, or `no_responders`. A request to a
  # consumer that is not made yet times out too, so each fetch is asked once office's own answers.
  @rights """
  for app <- [:gnat], do: {:ok, _apps} = Application.ensure_all_started(app)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)

  connect = fn name ->
    secret =
      case Ehos.Operator.Kube.current().get(conn, "v1", "Secret", "ehos-bus", name) do
        {:ok, secret} -> secret
        {:error, reason} -> raise Ehos.Cluster.describe(reason)
      end

    {:ok, json} = Ehos.Operator.BusProxy.config_of(secret)
    {:ok, config} = Ehos.BusProxy.Config.parse(json)
    connection = :"rights_\#{config.application}"

    {:ok, _supervisor} =
      Gnat.ConnectionSupervisor.start_link(Ehos.BusProxy.connection_options(config, connection))

    Enum.find_value(1..50, fn _ ->
      is_pid(GenServer.whereis(connection)) || (Process.sleep(200) && nil)
    end) || raise "\#{config.application}'s user did not connect"

    connection
  end

  billing = connect.("BILLING")
  office = connect.("OFFICE")
  durable = "DURABLE"

  ask = fn connection, subject, body ->
    case Gnat.request(connection, subject, body, receive_timeout: 2_000) do
      {:ok, _message} -> "answered"
      {:error, :timeout} -> "refused"
      {:error, reason} -> to_string(reason)
    end
  end

  next = "$JS.API.CONSUMER.MSG.NEXT.billing." <> durable
  pull = ~s({"batch":1,"no_wait":true})

  # Office's consumer is made in the stream's pass or the next: until then nothing answers its
  # requests, so its own fetch is asked again for a minute, and billing's only once it answers.
  own_fetch =
    Enum.find_value(1..30, "refused", fn _ ->
      case ask.(office, next, pull) do
        "answered" -> "answered"
        _not_yet -> Process.sleep(2_000) && nil
      end
    end)

  results = %{
    "billing_publishes_its_own" => ask.(billing, "INVOICES", ~s({"invoice_id":"1"})),
    "office_publishes_billings" => ask.(office, "INVOICES", ~s({"invoice_id":"2"})),
    "office_fetches_its_own" => own_fetch,
    "billing_fetches_offices" =>
      ask.(billing, "$JS.API.CONSUMER.MSG.NEXT.billing." <> durable, ~s({"batch":1,"no_wait":true})),
    "office_gets_by_sequence" => ask.(office, "$JS.API.STREAM.MSG.GET.billing", ~s({"seq":1})),
    "billing_lists_streams" => ask.(billing, "$JS.API.STREAM.NAMES", ""),
    "billing_creates_a_stream" =>
      ask.(billing, "$JS.API.STREAM.CREATE.forged", ~s({"name":"forged","subjects":["forged.>"]})),
    "office_deletes_a_stream" => ask.(office, "$JS.API.STREAM.DELETE.billing", ""),
    "office_lists_consumers" => ask.(office, "$JS.API.CONSUMER.NAMES.billing", ""),
    "office_deletes_its_consumer" =>
      ask.(office, "$JS.API.CONSUMER.DELETE.billing." <> durable, "")
  }

  IO.puts("BUS_RIGHTS " <> Jason.encode!(results))
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-bus-proxies-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-bp-#{System.unique_integer([:positive])}"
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

    on_exit(fn ->
      for application <- ["billing", "office"] do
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

    await("#{environment}'s account was not made", 120, fn ->
      get(environment, ~s|{.status.conditions[?(@.type=="EventsAccount")].status}|) == "True"
    end)

    image = ehos_image()

    for {application, events} <- [
          {"billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["invoice_id"]}]}},
          {"office", %{"subscribes" => [%{"name" => @invoices, "consumers" => [@ledger]}]}}
        ] do
      kubectl!([
        "--as",
        governance,
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(deployment(application, environment, image, events), dir)
      ])
    end

    # Ready only once connected to NATS, as the user the operator issued it.
    for application <- ["billing", "office"] do
      name = BusProxy.name(%{application: application, environment: environment})

      await("#{application}'s bus proxy did not become ready", 240, fn ->
        kubectl(["-n", @bus, "get", "deployment", name, "-o", "jsonpath={.status.readyReplicas}"])
        |> then(fn {output, status} -> status == 0 and last_line(output) == "1" end)
      end)
    end

    await("billing's stream was not made", 180, fn ->
      get(environment, "{.status.eventsStreams}") == ~s(["billing"])
    end)

    %{environment: environment, env_namespace: env_namespace, dir: dir}
  end

  test "each workload is given its own proxy's address", context do
    env =
      kubectl!([
        "-n",
        context.env_namespace,
        "get",
        "deployment",
        "billing",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].env}"
      ])
      |> last_line()
      |> Jason.decode!()
      |> Map.new(&{&1["name"], &1["value"]})

    assert env["EHOS_BUS_URL"] == url(context, "billing")
  end

  test "a workload reaches its own proxy, and neither another application's nor NATS", context do
    output =
      as_owned(
        context.env_namespace,
        context.dir,
        Workload.selector(%{application: "billing"}),
        # The refusals first: `refused` gives up 35 s after the script started, so a late reach
        # before them would take their time.
        refusal("other", proxy_ip(context, "office"), 8080) <>
          refusal("nats", cluster_ip(namespace(), "ehos-nats"), 4222) <>
          reach("own", proxy_ip(context, "billing"), 8080)
      )

    assert output =~ "other-blocked"
    assert output =~ "nats-blocked"

    # How long, from its first try, the reach waited for kube-router to know the probe, in CI's
    # log for each run (#2286); the probe had waited five seconds and the refusals before it.
    case Regex.run(~r/^own-reached after \d+ s$/m, output) do
      [line] -> IO.puts("probe in #{context.env_namespace}: #{line}")
      nil -> flunk(output <> proxy_state(context, "billing"))
    end
  end

  test "a pod in another namespace, in ehos-egress, or in another proxy's place reaches no proxy",
       context do
    target = tried_once("billing", proxy_ip(context, "billing"), 8080)

    # A pod in ehos-system has no rule of its own: billing's proxy refuses it at once. ehos-egress
    # and the bus namespace hold their own rules, which a new pod gets a moment late.
    assert probe(namespace(), "", 0, context.dir, %{}, script: target) =~ "billing-blocked"

    refused = refusal("billing", proxy_ip(context, "billing"), 8080)
    assert as_owned("ehos-egress", context.dir, %{}, refused) =~ "billing-blocked"

    office_proxy = BusProxy.selector(%{application: "office", environment: context.environment})
    assert as_owned(@bus, context.dir, office_proxy, refused) =~ "billing-blocked"
  end

  test "one application's NATS user reaches none of another's, and no stream or consumer of its own",
       context do
    assert rights(context) == %{
             "billing_publishes_its_own" => "answered",
             "office_publishes_billings" => "refused",
             "office_fetches_its_own" => "answered",
             "billing_fetches_offices" => "refused",
             "office_gets_by_sequence" => "refused",
             "billing_lists_streams" => "refused",
             "billing_creates_a_stream" => "refused",
             "office_deletes_a_stream" => "refused",
             "office_lists_consumers" => "refused",
             "office_deletes_its_consumer" => "refused"
           }
  end

  defp rights(context) do
    names = fn application ->
      BusProxy.name(%{application: application, environment: context.environment})
    end

    script =
      @rights
      |> String.replace(~s("BILLING"), inspect(names.("billing")))
      |> String.replace(~s("OFFICE"), inspect(names.("office")))
      |> String.replace(~s("INVOICES"), inspect(@invoices))
      |> String.replace(
        ~s("DURABLE"),
        inspect(Streams.consumer_name("office", @invoices, @ledger))
      )

    script
    |> operator_eval!()
    |> String.split("\n", trim: true)
    |> Enum.find_value(fn
      "BUS_RIGHTS " <> json -> Jason.decode!(json)
      _line -> nil
    end)
  end

  defp url(context, application),
    do: BusProxy.url(%{application: application, environment: context.environment})

  # A connection the target's rules let through once they know the probe: kube-router adds a new
  # pod's address to another pod's allowed peers only at its next sync, which under CI's load came
  # after the probe's wait of five seconds (#2286). So it is tried every 2 seconds, 6 times, about
  # 25 s at most, as `utility_service_test.exs` does; a refusal is never asked this way. The time
  # it prints counts from its own first try, not from the script's start.
  defp reach(label, host, port) do
    "#{label}_start=$SECONDS; for try in $(seq 1 6); do " <>
      "if timeout 2 bash -c '< /dev/tcp/#{host}/#{port}'; " <>
      "then echo \"#{label}-reached after $((SECONDS - #{label}_start)) s\"; break; fi; " <>
      "if [ \"$try\" = 6 ]; then echo #{label}-blocked; else sleep 2; fi; done\n"
  end

  # A connection only the target's rules refuse, from a pod they never let through: tried once
  # (`Ehos.ClusterCase.probe/6`).
  defp tried_once(label, host, port) do
    "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}'; then echo #{label}-reached; " <>
      "else echo #{label}-blocked; fi\n"
  end

  # What a failed reach says of the proxy: its pods, their restarts and the end of their log, so a
  # proxy restarting or not ready is told apart from a rule not yet in place.
  defp proxy_state(context, application) do
    selector =
      BusProxy.selector(%{application: application, environment: context.environment})
      |> Enum.map_join(",", fn {key, value} -> "#{key}=#{value}" end)

    {pods, _status} = kubectl(["-n", @bus, "get", "pods", "-l", selector, "-o", "wide"])

    logs = fn extra ->
      {logs, _status} =
        kubectl(["-n", @bus, "logs", "-l", selector, "--tail", "20", "--prefix"] ++ extra)

      logs
    end

    # A restarted container's own log says why it stopped; without a restart, kubectl says so.
    "\n#{application}'s proxy:\n#{pods}\n#{logs.([])}\nBefore its last restart:\n" <>
      logs.(["--previous"])
  end

  # The same, for a connection the probe's own rules refuse: tried until they are in place, with
  # the probe's `refused` (`Ehos.ClusterCase.probe/6`).
  defp refusal(label, host, port) do
    "if refused #{host} #{port}; " <>
      "then echo \"#{host}:#{port} #{label}-blocked after ${SECONDS} s\"; " <>
      "else echo #{label}-reached; fi\n"
  end

  # A bash script run in a pod with `labels` in `ns`, made as the ReplicaSet controller makes the
  # pods there, and owned by something else, so no Deployment there adopts it.
  defp as_owned(ns, dir, labels, script) do
    owner = "bus-test-owner-#{System.unique_integer([:positive])}"
    kubectl!(["-n", ns, "create", "configmap", owner])

    try do
      uid =
        kubectl!(["-n", ns, "get", "configmap", owner, "-o", "jsonpath={.metadata.uid}"])
        |> last_line()

      probe(ns, "", 0, dir, labels,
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
    after
      kubectl(["-n", ns, "delete", "configmap", owner, "--wait=false"])
    end
  end

  # A Service's address in the cluster, so that a connection refused is the network rule's, and
  # never a name the probe's pod could not resolve.
  defp cluster_ip(ns, service) do
    kubectl!(["-n", ns, "get", "service", service, "-o", "jsonpath={.spec.clusterIP}"])
    |> last_line()
  end

  defp proxy_ip(context, application),
    do:
      cluster_ip(
        @bus,
        BusProxy.name(%{application: application, environment: context.environment})
      )

  defp get(environment, path) do
    kubectl_stdout!([
      "-n",
      namespace(),
      "get",
      "ehosenvironment",
      environment,
      "-o",
      "jsonpath=#{path}"
    ])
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

  defp deployment(application, environment, image, events) do
    %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "#{application}-#{environment}",
        "labels" => %{
          Ehos.Cluster.application_label() => application,
          Ehos.Cluster.environment_label() => environment
        }
      },
      "spec" =>
        Map.merge(
          %{
            "application" => application,
            "environment" => environment,
            "image" => image,
            "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
            "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
          },
          events
        )
    }
  end
end

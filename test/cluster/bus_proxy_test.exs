defmodule Ehos.Cluster.BusProxyTest do
  # D-206's proxy confirmation, against the chart's NATS server (#1959): a batch published through
  # billing's proxy reaches office's consumer through office's proxy, once for a repeated id, and is
  # not handed out again once acknowledged; a name or a field not approved, a message over 256 KiB
  # or a batch over 100 messages is refused whole; a fetch for a consumer not held, a second poll on
  # one consumer, a wait over 30 seconds and an acknowledgement of another consumer are refused.
  #
  # Both proxies run in the operator's container, which reaches NATS and the test's calls, each with
  # a user of the environment's account issued here with the rights the operator gives a proxy; the
  # proxies the operator runs, their rule and their users are bus_proxies_test.exs's. Async: its
  # environment and deployments are its own.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(10)

  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"

  # Run in the operator's container with `bin/ehos eval`: starts billing's and office's proxies on
  # local ports, each with a user of the account of the environment whose uid is ENVIRONMENT_UID,
  # calls them, and prints what each call answered as one JSON object.
  @proxies """
  for app <- [:gnat, :bandit, :req], do: {:ok, _apps} = Application.ensure_all_started(app)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.{Jwt, Nkey, Streams}

  invoices = "INVOICES"
  ledger = "LEDGER"
  durable = Streams.consumer_name("office", invoices, ledger)
  now = DateTime.utc_now()

  proxy = fn name, port, publish, subscribe, document ->
    seed = Nkey.new(:user)
    public_key = Nkey.public_key(seed)

    jwt =
      Jwt.user(account, public_key,
        name: "cluster-test-" <> name,
        issued_at: now,
        expires_at: DateTime.add(now, 10, :minute),
        publish: publish,
        subscribe: subscribe ++ ["_INBOX." <> public_key <> ".>"]
      )

    nats = %{
      "url" => "tls://\#{settings.host}:\#{settings.port}",
      "ca" => :public_key.pem_encode([{:Certificate, ca, :not_encrypted}]),
      "jwt" => jwt,
      "seed" => seed
    }

    {:ok, config} =
      document
      |> Map.merge(%{"application" => name, "environment" => "test", "nats" => nats})
      |> Jason.encode!()
      |> Ehos.BusProxy.Config.parse()

    {:ok, _pid} =
      Ehos.BusProxy.children(
        settings: %Ehos.BusProxy.Settings{port: port, config: config},
        connection: :"bus_proxy_\#{name}",
        polls: :"bus_proxy_polls_\#{name}"
      )
      |> Supervisor.start_link(strategy: :one_for_one)

    Enum.find_value(1..50, fn _ ->
      Req.get!("http://localhost:\#{port}/health/ready", retry: false).status == 200 ||
        (Process.sleep(200) && nil)
    end) || raise "the proxy of \#{name} did not connect to NATS"

    "http://localhost:\#{port}"
  end

  billing =
    proxy.("billing", 18_081, [invoices], [], %{
      "publishes" => [%{"name" => invoices, "fields" => ["invoice_id"]}]
    })

  office =
    proxy.(
      "office",
      18_082,
      ["$JS.API.CONSUMER.MSG.NEXT.billing." <> durable, "$JS.ACK.billing." <> durable <> ".>"],
      [],
      %{
        "consumers" => [
          %{"consumer" => ledger, "name" => invoices, "stream" => "billing", "durable" => durable}
        ]
      }
    )

  call = fn base, path, body ->
    response = Req.post!(base <> path, json: body, retry: false, receive_timeout: 40_000)
    {response.status, response.body}
  end

  answer = fn {status, body} ->
    case body do
      %{"error" => %{"reason" => reason}} -> "\#{status} \#{reason}"
      # JetStream promises no order, so the ids are sorted.
      %{"messages" => messages} ->
        "\#{status} " <> (messages |> Enum.map(& &1["id"]) |> Enum.sort() |> Enum.join(","))
      _other -> "\#{status}"
    end
  end

  message = fn id, payload ->
    %{"id" => id, "key" => "key-" <> id, "name" => invoices, "correlation_id" => "run-1",
      "payload" => payload}
  end

  fetch = fn given ->
    call.(office, "/v1/fetch", Map.merge(%{"consumer" => ledger, "name" => invoices}, given))
  end

  results = %{}
  batch = %{"messages" => [message.("e1", %{"invoice_id" => "1"}), message.("e2", %{"invoice_id" => "2"})]}
  results = Map.put(results, "publish", answer.(call.(billing, "/v1/publish", batch)))
  results = Map.put(results, "publish_again", answer.(call.(billing, "/v1/publish", batch)))

  results =
    Map.put(results, "name_not_approved", answer.(call.(billing, "/v1/publish", %{"messages" => [
      message.("e6", %{"invoice_id" => "6"}), %{message.("e3", %{}) | "name" => "billing.invoice_voided.v1"}]})))

  results =
    Map.put(results, "field_not_approved", answer.(call.(billing, "/v1/publish", %{"messages" => [
      message.("e4", %{"invoice_id" => "4", "customer_email" => "a@example.com"})]})))

  results =
    Map.put(results, "too_large", answer.(call.(billing, "/v1/publish", %{"messages" => [
      message.("e5", %{"invoice_id" => String.duplicate("x", 300_000)})]})))

  results =
    Map.put(results, "too_many", answer.(call.(billing, "/v1/publish", %{"messages" =>
      for(i <- 1..101, do: message.("m\#{i}", %{"invoice_id" => "\#{i}"}))})))

  results =
    Map.put(results, "not_approved_for_office", answer.(call.(office, "/v1/publish", batch)))

  # Office's consumer is made in the stream's pass or the next: until then NATS has none to answer.
  {status, %{"messages" => delivered}} =
    Enum.find_value(1..60, fn _ ->
      case fetch.(%{"max_messages" => 10, "wait_ms" => 5_000}) do
        {503, _body} -> Process.sleep(1_000) && nil
        answered -> answered
      end
    end)
  results = Map.put(results, "fetch", answer.({status, %{"messages" => delivered}}))

  results =
    Map.put(results, "ack", Enum.map_join(delivered, ",", &answer.(call.(office, "/v1/ack", %{"ack" => &1["ack"]}))))

  # Each acknowledgement was confirmed, so the consumer holds none still pending.
  {:ok, info} =
    Ehos.Operator.Nats.JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test-acks", fn c ->
      Ehos.Operator.Nats.JetStream.request(c, "$JS.API.CONSUMER.INFO.billing." <> durable, "")
    end)
  results = Map.put(results, "ack_pending", info["num_ack_pending"])

  polling = Task.async(fn -> fetch.(%{"wait_ms" => 3_000}) end)
  Process.sleep(500)
  results = Map.put(results, "second_poll", answer.(fetch.(%{"wait_ms" => 0})))
  results = Map.put(results, "after_ack", answer.(Task.await(polling, 10_000)))

  results =
    Map.put(results, "consumer_not_held", answer.(fetch.(%{"consumer" => "office.other:inbox:invoices"})))

  results = Map.put(results, "long_wait", answer.(fetch.(%{"wait_ms" => 30_001})))

  forged = "$JS.ACK.billing.office_sother.1.1.1.1700000000000000000.0"
  results = Map.put(results, "forged_ack", answer.(call.(office, "/v1/ack", %{"ack" => forged})))

  IO.puts("BUS_PROXY " <> Jason.encode!(results))
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-bus-proxy-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-bus-#{System.unique_integer([:positive])}"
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

    await("billing's stream was not made", 180, fn ->
      get(environment, "{.status.eventsStreams}") == ~s(["billing"])
    end)

    %{uid: get(environment, "{.metadata.uid}")}
  end

  test "a proxy publishes only what is approved, and hands out only its application's consumers",
       c do
    assert proxies(c.uid) == %{
             "publish" => "200",
             "publish_again" => "200",
             "name_not_approved" => "403 not_approved",
             "field_not_approved" => "403 not_approved",
             "too_large" => "413 too_large",
             "too_many" => "413 too_many",
             "not_approved_for_office" => "403 not_approved",
             "fetch" => "200 e1,e2",
             "ack" => "200,200",
             "ack_pending" => 0,
             "second_poll" => "503 busy",
             "after_ack" => "200 ",
             "consumer_not_held" => "403 not_granted",
             "long_wait" => "400 invalid",
             "forged_ack" => "403 not_granted"
           }
  end

  defp proxies(uid) do
    script =
      @proxies
      |> String.replace("ENVIRONMENT_UID", uid)
      |> String.replace(~s("INVOICES"), inspect(@invoices))
      |> String.replace(~s("LEDGER"), inspect(@ledger))

    ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"]
    |> Kernel.++(["--", "/app/bin/ehos", "eval", script])
    |> kubectl_stdout!()
    |> String.split("\n", trim: true)
    |> Enum.find_value(fn
      "BUS_PROXY " <> json -> Jason.decode!(json)
      _line -> nil
    end)
  end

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

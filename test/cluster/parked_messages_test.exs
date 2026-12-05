defmodule Ehos.Cluster.ParkedMessagesTest do
  # D-216 (#2108): a message a subscriber does not take is parked in its environment, the
  # environment's status names it, and a person's request delivers it again to that durable
  # consumer alone. The message is terminated, as the bus proxy terminates one it cannot read:
  # its 10 deliveries take hours, by design, and the operator parks both alike.
  #
  # Async: its environment and deployments are its own, written to the cluster rather than made
  # through the governance plane, and EHOS's image stands in for both applications: only their
  # objects matter here. NATS is reached as a user of the environment's account, from the
  # operator's own container.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.Nats.Streams

  @moduletag :tmp_dir
  @moduletag evidence: "D-216"
  @moduletag timeout: :timer.minutes(10)

  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"

  # Run in the operator's container with `bin/ehos eval`, as the operator: as a user of the account
  # of the environment whose uid is __ENVIRONMENT_UID__, it publishes an invoice when __ACTION__ is
  # `publish`, and then takes the next message of office's durable consumer __CONSUMER__: it
  # terminates it when __ACTION__ is `publish`, and acknowledges it otherwise. It prints the subject
  # and the payload of the message it took, or `none`.
  @consume """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "__ENVIRONMENT_UID__")

  Ehos.Operator.Nats.JetStream.as_account(
    settings,
    ca,
    account,
    DateTime.utc_now(),
    "cluster-test",
    fn connection ->
      if "__ACTION__" == "publish" do
        {:ok, %{body: body}} =
          Gnat.request(connection, "#{@invoices}", ~s({"invoice_id":"inv-1"}),
            headers: [{"Nats-Msg-Id", "event-1"}]
          )

        %{"stream" => "billing"} = Jason.decode!(body)
      end

      # JetStream delivers a pulled message on its own subject, to the pull's subscription, so
      # `Gnat.request`, which matches an answer by its subject, drops it. The pull is answered on
      # an inbox of this user's own, the one an answer to a request comes to.
      {:ok, %{topic: answer}} = Gnat.request(connection, "$JS.API.INFO", "")
      [prefix, key | _token] = String.split(answer, ".")
      inbox = Enum.join([prefix, key, "pull"], ".")
      {:ok, subscription} = Gnat.sub(connection, self(), inbox)
      next = "$JS.API.CONSUMER.MSG.NEXT.billing.__CONSUMER__"

      # A pull NATS ends with a status, such as 408 once it expires, is asked again: up to 6
      # times, 5 seconds each.
      taken =
        Enum.reduce_while(1..6, nil, fn _try, _last ->
          :ok = Gnat.pub(connection, next, ~s({"batch":1,"expires":5000000000}), reply_to: inbox)

          receive do
            {:msg, %{sid: ^subscription, reply_to: "$JS.ACK." <> _} = message} -> {:halt, message}
            {:msg, %{sid: ^subscription} = status} -> {:cont, status}
          after
            10_000 -> {:cont, :no_answer}
          end
        end)

      case taken do
        %{reply_to: "$JS.ACK." <> _ = ack, topic: subject, body: payload} ->
          said = if "__ACTION__" == "publish", do: "+TERM cluster test", else: "+ACK"
          :ok = Gnat.pub(connection, ack, said)
          Gnat.ping(connection)
          IO.puts("NATS_TAKEN " <> subject <> " " <> payload)

        last ->
          IO.puts("NATS_LAST " <> inspect(last))
          IO.puts("NATS_TAKEN none")
      end
    end,
    ["billing.>", "$JS.ACK.>"]
  )
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-parked-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-parked-#{System.unique_integer([:positive])}"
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

    %{environment: environment, uid: uid(environment), governance: governance, dir: dir}
  end

  test "a message office did not take is parked, named, and delivered again to office alone",
       c do
    consumer = Streams.consumer_name("office", @invoices, @ledger)

    await("billing's stream and office's consumer were not made", 180, fn ->
      # `[*]`, not `[0]`: kubectl refuses an index past an empty list, and the await would stop.
      get(c.environment, "{.status.eventsStreams}") == ~s(["billing"]) and
        get(c.environment, "{.status.eventsDelivery[*].consumer}") == consumer
    end)

    published = consume(c.uid, consumer, "publish")
    assert last_line(published) == ~s(NATS_TAKEN #{@invoices} {"invoice_id":"inv-1"}), published

    await("the terminated message was not parked", 180, fn ->
      get(c.environment, "{.status.eventsParked.count}") == "1"
    end)

    assert get(c.environment, "{.status.eventsParked.messages[0].consumer}") == consumer
    assert get(c.environment, "{.status.eventsParked.messages[0].id}") == "event-1"
    assert get(c.environment, "{.status.eventsParked.messages[0].reason}") == "cluster test"
    assert parked_condition(c.environment) == {"False", "Parked"}

    # Office takes nothing more until a person asks: the parked copy is not the consumer's.
    assert c.uid |> consume(consumer, "take") |> last_line() == "NATS_TAKEN none"

    sequence =
      c.environment |> get("{.status.eventsParked.messages[0].sequence}") |> String.to_integer()

    ask_parked(c, %{
      "id" => "r-1",
      "action" => "deliver",
      "consumer" => consumer,
      "sequence" => sequence
    })

    await("the request was not done", 180, fn ->
      get(c.environment, "{.status.eventsParked.handled}") == ~s(["r-1"]) and
        get(c.environment, "{.status.eventsParked.count}") == "0"
    end)

    again = consume(c.uid, consumer, "take")

    assert last_line(again) ==
             ~s(NATS_TAKEN #{@invoices}.again.#{consumer} {"invoice_id":"inv-1"}),
           again

    await("the condition did not say that nothing is parked", 120, fn ->
      parked_condition(c.environment) == {"True", "NothingParked"}
    end)
  end

  # A person's request, as the governance plane writes it: server-side apply, as a writer of its
  # own, of the requests alone.
  defp ask_parked(c, request) do
    object = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => c.environment},
      "spec" => %{"eventsParkedRequests" => [request]}
    }

    kubectl!([
      "--as",
      c.governance,
      "-n",
      namespace(),
      "apply",
      "--server-side",
      "--field-manager=ehos-governance-parked",
      "-f",
      write!(object, c.dir)
    ])
  end

  defp consume(uid, consumer, action) do
    @consume
    |> String.replace("__ENVIRONMENT_UID__", uid)
    |> String.replace("__CONSUMER__", consumer)
    |> String.replace("__ACTION__", action)
    |> operator_eval!()
  end

  defp parked_condition(environment),
    do:
      {get(environment, ~s|{.status.conditions[?(@.type=="EventsParked")].status}|),
       get(environment, ~s|{.status.conditions[?(@.type=="EventsParked")].reason}|)}

  defp uid(environment), do: get(environment, "{.metadata.uid}")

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

defmodule Ehos.Cluster.NatsStreamsTest do
  # D-206 (#1954): the operator makes an environment's streams and durable consumers on the chart's
  # NATS server from what its deployments carry, removes a consumer whose grant is dropped, and
  # makes a stream the server lost again, recording whose it was. #2107: it records how each
  # consumer takes its messages, here three that no one fetches. D-226 (#2413): a consumer whose
  # grant was revoked and given again while no pass ran gets nothing published in between. D-228
  # (#2475): one whose new grant is ahead of the operator's clock is made again at once. What
  # the account holds is read as a user of it, from the operator's own container.
  #
  # Async: its environment and deployments are its own, written to the cluster rather than made
  # through the governance plane, and EHOS's image stands in for both applications: only their
  # objects matter here, not what their pods run.
  use Ehos.ClusterCase, async: true

  import Ehos.ClusterNatsStreams

  alias Ehos.Operator.Nats.Streams

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  # Four waits of up to 180 s each, and what a failed one prints, fit in it.
  @moduletag timeout: :timer.minutes(15)

  @invoices Ehos.ClusterNatsStreams.invoices()
  @ledger "office.ledger:inbox:invoices"
  @clinic Ehos.ClusterNatsStreams.clinic()

  # Run in the operator's container with `bin/ehos eval`, as the operator: as a user of the account
  # of the environment whose uid is ENVIRONMENT_UID, it prints each stream of the applications with
  # its consumers, or deletes every stream first when ACTION is `empty`, as a lost store leaves the
  # account.
  @account """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    {:ok, streams} = JetStream.stream_names(connection)
    if "ACTION" == "empty", do: Enum.each(streams, &(:ok = JetStream.delete_stream(connection, &1)))
    {:ok, streams} = JetStream.stream_names(connection)
    # D-216: the streams that park messages come and go with the subscribers; not counted here.
    streams = streams -- Ehos.Operator.Nats.Parking.streams()

    held =
      Enum.map_join(Enum.sort(streams), ";", fn stream ->
        {:ok, consumers} = JetStream.consumer_names(connection, stream)
        stream <> "=" <> Enum.join(Enum.sort(consumers), ",")
      end)

    IO.puts("NATS_STREAMS " <> held)
  end)
  # A refused connection answers an error and prints nothing. Read inside a wait, it is said as
  # what was seen, so the wait goes on and its end shows it with the diagnosis; otherwise the
  # eval fails with it.
  |> case do
    {:error, reason} when "ACTION" == "list" -> IO.puts("NATS_REFUSED \#{reason}")
    {:error, reason} -> raise "NATS: \#{reason}"
    _done -> :ok
  end
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-nats-streams-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-streams-#{System.unique_integer([:positive])}"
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
      condition(environment, "EventsAccount") == "True"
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

    %{
      environment: environment,
      uid: uid(environment),
      governance: governance,
      image: image,
      dir: dir
    }
  end

  test "an environment's streams and consumers follow what is in force, and come back after the server loses them",
       c do
    consumer = Streams.consumer_name("office", @invoices, @ledger)

    await_seen("billing's stream and office's consumer were not made", c, fn ->
      held = held(c.uid)

      streams =
        held == "NATS_STREAMS billing=#{consumer}" && recorded(c.environment, "eventsStreams")

      {streams == ~s(["billing"]), {held, streams}}
    end)

    # #2107: no one fetches office's messages, and the status says they wait.
    assert c.uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("office's consumer was not recorded with three messages waiting", c, fn ->
      seen = waiting(c.environment)
      {seen == {"3", "0", "True"}, seen}
    end)

    # The version in force no longer subscribes.
    kubectl!([
      "--as",
      c.governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(deployment("office", c.environment, c.image, %{}), c.dir)
    ])

    await_seen("office's consumer was not removed with its grant", c, fn ->
      seen = held(c.uid)
      {seen == "NATS_STREAMS billing=", seen}
    end)

    # The operator's next pass may make it again before this answers.
    _held = emptied(c.uid)

    await_seen("billing's lost stream was not made again", c, fn ->
      held = held(c.uid)
      lost = held == "NATS_STREAMS billing=" && recorded(c.environment, "eventsStreamsLost")
      {is_binary(lost) and lost =~ ~s("stream":"billing"), {held, lost}}
    end)
  end

  # D-226 (#2413): the operator sees the grant revoked and given again in one write, as it does
  # when it was stopped while both happened. The consumer the earlier grant made holds the three
  # messages published before the later grant; the operator makes it again, at the later grant's
  # time, and it holds only what is published after.
  @tag evidence: "D-226"
  test "a consumer whose grant was revoked and given again while no pass ran gets nothing published in between",
       c do
    environment = "cluster-test-regrant-#{System.unique_integer([:positive])}"
    c = %{c | environment: environment}
    consumer = Streams.consumer_name("clinic", @invoices, @clinic)

    kubectl!(
      ["--as", c.governance, "-n", namespace(), "apply", "-f"] ++
        [write!(environment(environment), c.dir)]
    )

    on_exit(fn ->
      for application <- ["billing", "clinic"] do
        kubectl(
          ["-n", namespace(), "delete", "ehosdeployment", "#{application}-#{environment}"] ++
            ["--ignore-not-found", "--wait=false"]
        )
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
    end)

    await_seen("#{environment}'s account was not made", c, fn ->
      account = condition(environment, "EventsAccount")
      {account == "True", account}
    end)

    uid = uid(environment)
    first = granted_now(-60)

    apply_events = fn application, events ->
      kubectl!(
        ["--as", c.governance, "-n", namespace(), "apply", "-f"] ++
          [write!(deployment(application, environment, c.image, events), c.dir)]
      )
    end

    apply_events.("billing", %{
      "publishes" => [%{"name" => @invoices, "fields" => ["invoice_id"]}]
    })

    apply_events.("clinic", clinic_granted(first))

    await_seen("clinic's consumer was not made from its grant", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{first}", seen}
    end)

    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold the three messages", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{first}", seen}
    end)

    # After the three were published, by the clocks of this machine and the server alike.
    Process.sleep(2_000)
    again = granted_now(1)
    apply_events.("clinic", clinic_granted(again))

    await_seen("clinic's consumer was not made again from its later grant", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{again}", seen}
    end)

    # Once the later grant's time has passed, what is published reaches it.
    Process.sleep(2_000)
    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold what was published after its grant", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{again}", seen}
    end)
  end

  # D-228 (#2475): a later grant more than 1 minute ahead of the operator's clock replaces the
  # consumer the earlier grant made at once, starting at that time, which NATS takes though it is
  # ahead: what was published before the consumer was made again does not reach it. NATS reads a
  # start time only to choose the first message, when it makes the consumer, so what is published
  # after that reaches it.
  @tag evidence: "D-228"
  test "a consumer whose new grant is ahead of the operator's clock is made again at once, and gets nothing published before that",
       c do
    environment = "cluster-test-ahead-#{System.unique_integer([:positive])}"
    c = %{c | environment: environment}
    consumer = Streams.consumer_name("clinic", @invoices, @clinic)

    kubectl!(
      ["--as", c.governance, "-n", namespace(), "apply", "-f"] ++
        [write!(environment(environment), c.dir)]
    )

    on_exit(fn ->
      for application <- ["billing", "clinic"] do
        kubectl(
          ["-n", namespace(), "delete", "ehosdeployment", "#{application}-#{environment}"] ++
            ["--ignore-not-found", "--wait=false"]
        )
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
    end)

    await_seen("#{environment}'s account was not made", c, fn ->
      account = condition(environment, "EventsAccount")
      {account == "True", account}
    end)

    uid = uid(environment)
    first = granted_now(-60)

    apply_events = fn application, events ->
      kubectl!(
        ["--as", c.governance, "-n", namespace(), "apply", "-f"] ++
          [write!(deployment(application, environment, c.image, events), c.dir)]
      )
    end

    apply_events.("billing", %{
      "publishes" => [%{"name" => @invoices, "fields" => ["invoice_id"]}]
    })

    apply_events.("clinic", clinic_granted(first))

    await_seen("clinic's consumer was not made from its grant", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{first}", seen}
    end)

    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold the three messages", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{first}", seen}
    end)

    # 10 minutes ahead: the test ends long before the clocks reach it.
    ahead = granted_now(600)
    apply_events.("clinic", clinic_granted(ahead))

    await_seen("clinic's consumer was not made again at once from its grant ahead", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{ahead}", seen}
    end)

    # D-231: the consumer made again starts at the grant's time, though NATS's clock has not
    # reached it; NATS reads that time only to choose the first message.
    await_seen("clinic's consumer made again does not start at its grant's time", c, fn ->
      seen = consumer_start(uid, consumer)
      {seen == "NATS_START by_start_time #{ahead}", seen}
    end)

    await_seen("the environment did not say that the grant is ahead", c, fn ->
      refused = status(environment, ~s|{.status.conditions[?(@.type=="EventsStreams")].message}|)
      {refused =~ "more than 1 minute after the clock of the operator", refused}
    end)

    # The pass that refused the time keeps the consumer it made: what is published now reaches it,
    # and only that.
    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold the three messages published after it", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{ahead}", seen}
    end)
  end

  # What the account holds, read inside a wait: a read that the API server was too slow for says
  # nothing of the streams, so the wait goes on to its bound (#2227).
  defp held(uid) do
    case uid |> account_script("list") |> operator_read() do
      {:ok, stdout} -> last_line(stdout)
      :slow -> :slow
    end
  end

  # Deletes every stream of the account, which must not be taken for a state not reached yet.
  defp emptied(uid), do: uid |> account_script("empty") |> operator_eval!() |> last_line()

  defp account_script(uid, action),
    do: @account |> String.replace("ENVIRONMENT_UID", uid) |> String.replace("ACTION", action)

  # What the status recorded of office's consumer: the messages waiting, those not acknowledged,
  # and the condition that says whether any consumer has a problem.
  defp waiting(environment) do
    {status(environment, "{.status.eventsDelivery[0].waiting}"),
     status(environment, "{.status.eventsDelivery[0].unacknowledged}"),
     status(environment, ~s|{.status.conditions[?(@.type=="EventsDelivery")].status}|)}
  end

  defp recorded(environment, field), do: status(environment, "{.status.#{field}}")
end

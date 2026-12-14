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

  alias Ehos.Operator.Nats.Streams

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  # Four waits of up to 180 s each, and what a failed one prints, fit in it.
  @moduletag timeout: :timer.minutes(15)

  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"
  @clinic "clinic.records:inbox:invoices"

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

  # Run in the operator's container as `@account` is: as a user of the account that may publish on
  # billing's stream, it publishes three invoices, each acknowledged by the stream.
  @publish """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.{Jwt, Nkey}

  seed = Nkey.new(:user)
  inbox = "_INBOX." <> Nkey.public_key(seed) <> "."
  now = DateTime.utc_now()

  jwt =
    Jwt.user(account, Nkey.public_key(seed),
      name: "cluster-test-publisher",
      issued_at: now,
      expires_at: DateTime.add(now, 5, :minute),
      publish: ["billing.>"],
      subscribe: [inbox <> ">"]
    )

  user =
    settings
    |> Ehos.Operator.Nats.connection_settings(ca, %{seed: seed, jwt: jwt})
    |> Map.merge(%{no_responders: true, inbox_prefix: inbox})

  {:ok, connection} = Ehos.Operator.Nats.Connector.current().connect(user)

  for n <- 1..3 do
    {:ok, %{body: body}} = Gnat.request(connection, "#{@invoices}", ~s({"n":\#{n}}))
    %{"stream" => "billing"} = Jason.decode!(body)
  end

  IO.puts("NATS_PUBLISHED 3")
  """

  # Run in the operator's container as `@account` is: what the durable consumer CONSUMER_NAME of
  # billing's stream has not delivered, and the grant's time its metadata names.
  @consumer """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    case JetStream.consumer_info(connection, "billing", "CONSUMER_NAME") do
      {:ok, %{"num_pending" => pending} = info} ->
        granted = get_in(info, ["config", "metadata", "ehos_granted"])
        IO.puts("NATS_CONSUMER \#{pending} \#{granted}")

      other ->
        IO.puts("NATS_CONSUMER \#{inspect(other)}")
    end
  end)
  """

  # Run as `@consumer` is: where NATS starts the durable consumer CONSUMER_NAME of billing's stream,
  # its deliver policy and its start time in whole seconds (D-231).
  @consumer_start """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    with {:ok, %{"config" => config}} <-
           JetStream.consumer_info(connection, "billing", "CONSUMER_NAME"),
         {:ok, start, _offset} <- DateTime.from_iso8601(config["opt_start_time"] || "") do
      start = start |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      IO.puts("NATS_START \#{config["deliver_policy"]} \#{start}")
    else
      other -> IO.puts("NATS_START \#{inspect(other)}")
    end
  end)
  # A refused connection answers an error and prints nothing: said as what was seen, so the wait
  # goes on and its end shows it.
  |> case do
    {:error, reason} -> IO.puts("NATS_REFUSED \#{reason}")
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

  # Now, `seconds` later, in whole seconds, as the governance plane writes a grant's time.
  defp granted_now(seconds),
    do:
      DateTime.utc_now()
      |> DateTime.add(seconds + 1)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  defp clinic_granted(since),
    do: %{
      "subscribes" => [
        %{
          "name" => @invoices,
          "consumers" => [@clinic],
          "granted" => [%{"consumer" => @clinic, "since" => since}]
        }
      ]
    }

  defp consumer_seen(uid, consumer) do
    script =
      @consumer
      |> String.replace("ENVIRONMENT_UID", uid)
      |> String.replace("CONSUMER_NAME", consumer)

    case operator_read(script) do
      {:ok, stdout} -> last_line(stdout)
      :slow -> :slow
    end
  end

  defp consumer_start(uid, consumer) do
    script =
      @consumer_start
      |> String.replace("ENVIRONMENT_UID", uid)
      |> String.replace("CONSUMER_NAME", consumer)

    case operator_read(script) do
      {:ok, stdout} -> last_line(stdout)
      :slow -> :slow
    end
  end

  # Waits 180 s for `look` to answer `{true, seen}`, and fails with what it saw last: the account's
  # streams, `:slow` for a read the API server was too slow for, and what the status recorded, or
  # `false` where the streams did not match yet and the status was not read. Then the environment's
  # conditions and the operator's last log lines, with any seed or JWT cut out. A deadline, not a
  # count of looks: a slow read takes many seconds. A look that starts before the deadline ends
  # after it, by its own bounded retries.
  defp await_seen(what, c, look),
    do: seen_by(what, c, look, System.monotonic_time(:second) + 180)

  defp seen_by(what, c, look, deadline) do
    case look.() do
      {true, _seen} ->
        true

      {false, seen} ->
        if System.monotonic_time(:second) >= deadline,
          do: flunk("#{what} within 180 s; last seen: #{inspect(seen)}\n" <> diagnosis(c))

        Process.sleep(1_000)
        seen_by(what, c, look, deadline)
    end
  end

  defp diagnosis(c) do
    conditions =
      read(
        ["-n", namespace(), "get", "ehosenvironment", c.environment] ++
          ["-o", "jsonpath={.status.conditions}"]
      )

    logs =
      read(
        ["-n", namespace(), "logs", "deploy/ehos-operator", "--container", "operator"] ++
          ["--tail=40"]
      )

    "conditions: #{conditions}\noperator's last 40 lines:\n#{redacted(logs)}"
  end

  # Best effort: a failed read says its exit status and kubectl's error, not the test's end.
  defp read(args) do
    case kubectl_stdout(["--request-timeout=10s" | args]) do
      {stdout, _stderr, 0} -> stdout
      {_stdout, stderr, status} -> "unread (#{status}): #{String.trim(stderr)}"
    end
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

  defp publish(uid), do: @publish |> String.replace("ENVIRONMENT_UID", uid) |> operator_eval!()

  # What the status recorded of office's consumer: the messages waiting, those not acknowledged,
  # and the condition that says whether any consumer has a problem.
  defp waiting(environment) do
    {status(environment, "{.status.eventsDelivery[0].waiting}"),
     status(environment, "{.status.eventsDelivery[0].unacknowledged}"),
     status(environment, ~s|{.status.conditions[?(@.type=="EventsDelivery")].status}|)}
  end

  defp recorded(environment, field), do: status(environment, "{.status.#{field}}")

  # Read inside a wait: a read that fails, on a slow API server or another error, is a value the
  # wait goes past, and the failure says it.
  defp status(environment, path),
    do: read(["-n", namespace(), "get", "ehosenvironment", environment, "-o", "jsonpath=#{path}"])

  defp condition(environment, type),
    do: get(environment, ~s|{.status.conditions[?(@.type=="#{type}")].status}|)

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

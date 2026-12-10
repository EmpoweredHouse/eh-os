defmodule Ehos.Cluster.EventsClosingTest do
  # Stage 17's closing test (#2016): the rest of D-41's and D-206's confirmations, through three
  # applications a developer makes with `ehosctl init`, their workloads, their bus proxies and the
  # chart's NATS server. `events-a` publishes `events-a.entry_recorded.v1`; `events-b` subscribes
  # and is granted it in production; `events-c`'s code subscribes too, and its version in force
  # asks for nothing, so its proxy refuses its inbox. What each test asserts is read where the
  # applications keep it: the subscriber's inbox and log, in its schema; the server's stream; the
  # environment's status. Ehos.ClusterEvents builds, deploys and calls them.
  #
  # Each test records entries of its own and checks those alone, so the order ExUnit runs them in
  # does not matter. The tests that stop EHOS or empty the server's volume put both back, ready,
  # before they end.
  #
  # D-183's failover tier, since it stops the governance plane and the operator and empties NATS's
  # volume. Not async: no other module may meet either.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  import Ehos.ClusterEvents

  alias Ehos.Operator.Nats.Streams

  @moduletag timeout: :timer.minutes(30)

  @system ["-n", "ehos-system"]

  # Run in the operator's container with `bin/ehos eval`, as the operator, as nats_streams_test.exs
  # reads an account: what the JetStream API answers SUBJECT in the account of the environment whose
  # uid is ENVIRONMENT_UID, or nothing when the account has no such stream or consumer.
  @jet_stream_info """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    info =
      case JetStream.request(connection, "SUBJECT", "") do
        {:ok, %{} = info} -> info
        _none -> %{}
      end

    IO.puts("JET_STREAM_INFO " <> Jason.encode!(info))
  end)
  # A refused connection answers an error and prints nothing: the eval fails with it instead.
  |> case do
    {:error, reason} -> raise "NATS: \#{reason}"
    _done -> :ok
  end
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-events-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    # Each candidate's ephemeral environment counts against the installation's six (D-98): the
    # subscribers' go once their promotions are approved, the publisher's when the module ends.
    on_exit(fn -> remove_environment(candidate_environment()) end)
    built = load!(dir)
    _deployed = deploy!(built)
    for application <- [granted(), refused()], do: remove_environment(application <> "-candidate")

    await("production's stream of #{publisher()} was not made", 180, fn ->
      publisher() in streams()
    end)

    %{built: built}
  end

  # D-214, step 2 of assistants-through-mcp.md (#2041): a deployment from an application
  # `ehosctl init` made carries the assistant document its build wrote, and EHOS keeps it for the
  # deployment in force. The template's domain lists each capability a person may use, and the
  # person confirms each command and recording; never a query. events-a's entries contract answers
  # for its own capabilities instead, and features `record_entry` for the Cluster test of the MCP
  # server; `mix ehos.events.apps` writes it.
  @tag evidence: "D-214"
  test "EHOS keeps each application's assistant document for its deployment in force",
       %{built: built} do
    applications = [publisher(), granted(), refused()]
    in_force = assistants_in_force(applications)

    for name <- applications do
      document = Map.fetch!(in_force, name)
      assert document == Jason.decode!(built[name].assistant), "#{name}'s document in force"
      assert [_one | _more] = document["capabilities"]

      for capability <- document["capabilities"] do
        # The capability's name on both sides, so a failure's diff says which one it is.
        assert {capability["capability"], Map.take(capability, ["exposure", "opened_by"])} ==
                 {capability["capability"], opened(capability)}

        assert capability["confirm"] == capability["kind"] in ["command", "record"]
      end
    end

    names = for capability <- in_force[publisher()]["capabilities"], do: capability["capability"]
    assert "events-a.record_entry" in names
  end

  # D-41: a subscription its environment granted delivers each event once; a subscriber granted
  # nothing is delivered nothing. FM-08: the same entry published again under a new id leaves one
  # result, since the publication names `entry_id` as what makes one event.
  @tag evidence: "D-41"
  test "events-b's inbox takes each entry once, an entry under a new id too, and events-c's takes nothing" do
    %{"production" => token} = credentials(["production"])
    before = inbox(granted())
    first = record_entry!(token)

    # The inbox keeps the key the publisher gave, which `idempotent_on` makes from the entry alone.
    [%{"key" => key}] = await_inbox([first]) -- before
    again = "again-#{first}"

    assert {200, %{"published" => 1}} =
             publish([message(%{"entry_id" => first, "amount" => 7}, id: again, key: key)])

    entries = for _n <- 1..3, do: record_entry!(token)
    _taken = await_inbox(entries)

    # The bus promises no order, so the later entries do not show the repeat was handled: its
    # consumer having nothing left to deliver or acknowledge does. Each try starts a release in the
    # operator's container, a few seconds, so 30 tries wait some minutes.
    await("events-b's consumer still holds messages", 30, fn -> drained?("production") end)
    taken = inbox(granted())

    for entry <- [first | entries] do
      assert sightings(granted(), entry) == 1,
             "#{entry} was noted #{sightings(granted(), entry)} times"
    end

    assert Enum.count(taken, &(&1["key"] == key)) == 1
    refute Enum.any?(taken, &(&1["message_id"] == again))
    assert inbox(refused()) == []
  end

  # D-206's proxy confirmation, through the workload's own proxy: a field the version in force does
  # not approve is refused whole, and nothing of the batch is published.
  @tag evidence: "D-206"
  test "a field events-a's version does not approve is refused, with the whole batch" do
    entry = Ecto.UUID.generate()
    lawful = message(%{"entry_id" => Ecto.UUID.generate(), "amount" => 1})
    unlawful = message(%{"entry_id" => entry, "amount" => 1, "note" => "not approved"})

    assert {403, %{"error" => %{"reason" => "not_approved"}}} = publish([lawful, unlawful])

    %{"production" => token} = credentials(["production"])
    after_it = record_entry!(token)
    taken = await_inbox([after_it])

    refute Enum.any?(taken, &(&1["message_id"] in [lawful["id"], unlawful["id"]]))
    assert sightings(granted(), entry) == 0
  end

  # FM-22: the publisher's candidate, in its ephemeral environment, publishes into that
  # environment's account; nothing of it reaches production's subscriber.
  @tag evidence: "FM-22"
  test "an entry events-a's candidate records in its ephemeral environment reaches nothing in production" do
    tokens = credentials(["production", candidate_environment()])
    elsewhere = record_entry!(tokens[candidate_environment()], candidate_environment())

    await(
      "#{candidate_environment()}'s stream of #{publisher()} did not take the entry",
      120,
      fn ->
        Map.get(stream_state(candidate_environment(), publisher()), "messages", 0) > 0
      end
    )

    here = record_entry!(tokens["production"])
    _taken = await_inbox([here])

    assert sightings(granted(), elsewhere) == 0
  end

  # D-206's limits: a stream full of messages nobody takes discards its oldest, and still takes
  # its publisher's next message, which its subscriber receives.
  @tag evidence: "D-206"
  test "a full stream still takes events-a's entries, and events-b receives them" do
    # About 200 KiB each, under the proxy's 256 KiB: past the cluster's 8 MiB stream in 48.
    filler = String.duplicate("x", 200 * 1024)

    for _batch <- 1..6 do
      batch =
        for _n <- 1..8 do
          message(%{"entry_id" => filler}, name: flagged())
        end

      assert {200, %{"published" => 8}} = publish(batch)
    end

    state = stream_state("production", publisher())
    assert state["bytes"] <= 8 * 1024 * 1024
    assert state["first_seq"] > 1, "the full stream discarded nothing: #{inspect(state)}"

    %{"production" => token} = credentials(["production"])
    entry = record_entry!(token)
    _taken = await_inbox([entry])

    assert sightings(granted(), entry) == 1
  end

  # P-7: with the governance plane and the operator stopped, an entry events-a records still reaches
  # events-b, through what both had made before.
  @tag evidence: "P-7"
  test "with the governance plane and the operator stopped, an entry reaches events-b" do
    %{"production" => token} = credentials(["production"])
    stopped(["deployment/ehos-governance", "deployment/ehos-operator"])

    entry = record_entry!(token)
    _taken = await_inbox([entry])

    assert sightings(granted(), entry) == 1
  end

  # FM-04: with NATS's volume emptied, the operator makes the account, the stream and the durable
  # consumer again and records the stream it lost; the publisher's relay, reset, publishes its
  # whole log again under the same ids, and the subscriber's inbox keeps one result of each.
  @tag evidence: "FM-04"
  test "after NATS's volume is emptied, a reset relay publishes again and events-b notes each entry once" do
    %{"production" => token} = credentials(["production"])
    before = for _n <- 1..2, do: record_entry!(token)
    _taken = await_inbox(before)
    lost_before = lost_at(publisher())

    emptied!()

    # A loss recorded before, by an earlier run on this cluster, is not this one.
    await("the operator did not record #{publisher()}'s lost stream", 300, fn ->
      lost = lost_at(publisher())
      lost != nil and lost != lost_before
    end)

    reset_relay!()

    # The new stream holds the whole log published again, `before` among it, from its first
    # sequence: the reset, not a later entry, put them there.
    await("#{publisher()}'s relay did not publish its log again", 180, fn ->
      Map.get(stream_state("production", publisher()), "messages", 0) >= length(before)
    end)

    %{"production" => token} = credentials(["production"])
    later = record_entry!(token)
    _taken = await_inbox([later], 300)

    # `later` taken does not show the log published again was handled, since the bus promises no
    # order: events-b's consumer holding nothing more does.
    await("events-b's consumer still holds messages", 30, fn -> drained?("production") end)

    for entry <- [later | before] do
      assert sightings(granted(), entry) == 1,
             "#{entry} was noted #{sightings(granted(), entry)} times"
    end
  end

  defp message(payload, opts \\ []) do
    id = Keyword.get(opts, :id, "closing-#{Ecto.UUID.generate()}")

    %{
      "id" => id,
      "key" => Keyword.get(opts, :key, id),
      "name" => Keyword.get(opts, :name, recorded()),
      "correlation_id" => Ecto.UUID.generate(),
      "payload" => payload
    }
  end

  # Scales each of `targets` in ehos-system to zero until the test ends, then back, ready.
  defp stopped(targets) do
    for target <- targets do
      replicas =
        kubectl!(@system ++ ["get", target, "-o", "jsonpath={.spec.replicas}"]) |> last_line()

      kubectl!(@system ++ ["scale", "--replicas=0", target])

      on_exit(fn ->
        kubectl!(@system ++ ["scale", "--replicas=#{replicas}", target])
        kubectl!(@system ++ ["rollout", "status", "--timeout=5m", target])
      end)
    end

    for component <- ["governance", "operator"] do
      kubectl!(
        @system ++
          [
            "wait",
            "--for=delete",
            "pod",
            "-l",
            "app.kubernetes.io/component=#{component}",
            "--timeout=2m"
          ]
      )
    end
  end

  # The server's pod stopped, its claim deleted with what it held, and the server started again on
  # a new one, as a lost disk leaves it. However the test ends, the server is put back, ready.
  defp emptied! do
    nats = "statefulset/ehos-nats"

    replicas =
      kubectl!(@system ++ ["get", nats, "-o", "jsonpath={.spec.replicas}"]) |> last_line()

    on_exit(fn ->
      kubectl!(@system ++ ["scale", "--replicas=#{replicas}", nats])
      kubectl!(@system ++ ["rollout", "status", "--timeout=5m", nats])
    end)

    kubectl!(@system ++ ["scale", "--replicas=0", nats])

    kubectl!(
      @system ++
        ["wait", "--for=delete", "pod", "-l", "app.kubernetes.io/component=nats", "--timeout=3m"]
    )

    kubectl!(@system ++ ["delete", "pvc", "data-ehos-nats-0", "--wait=true", "--timeout=2m"])
    kubectl!(@system ++ ["scale", "--replicas=#{replicas}", nats])
    kubectl!(@system ++ ["rollout", "status", "--timeout=5m", nats])
  end

  # The state of `stream`, its messages and bytes, or nothing when the account has no such stream.
  defp stream_state(environment, stream) do
    jet_stream_info(environment, "$JS.API.STREAM.INFO.#{stream}")
    |> Map.get("state", %{})
    |> Map.take(["messages", "bytes", "first_seq"])
  end

  # Whether the durable consumer that events-b's inbox reads has taken and acknowledged every
  # message of the publisher's stream: past that, every message published before is handled.
  defp drained?(environment) do
    match?(%{"num_pending" => 0, "num_ack_pending" => 0}, consumer_info(environment))
  end

  defp consumer_info(environment) do
    consumer =
      Streams.consumer_name(
        granted(),
        publisher() <> ".entry_recorded.v1",
        granted() <> ".sightings:inbox:entry_seen"
      )

    jet_stream_info(environment, "$JS.API.CONSUMER.INFO.#{publisher()}.#{consumer}")
  end

  # Waits until events-b's inbox takes `entries`. When it does not, the failure also says what the
  # publisher's stream holds and what events-b's consumer delivered, so a reader sees which hop
  # the entries stopped at.
  defp await_inbox(entries, seconds \\ 120) do
    await_taken(granted(), entries, seconds)
  rescue
    error in ExUnit.AssertionError ->
      reraise %{error | message: error.message <> "\n" <> bus_state()}, __STACKTRACE__
  end

  # The operator answers for the server; while a test has it stopped, nothing can be read.
  defp bus_state do
    stream = stream_state("production", publisher())

    consumer =
      Map.take(consumer_info("production"), [
        "delivered",
        "ack_floor",
        "num_pending",
        "num_ack_pending",
        "num_redelivered",
        "num_waiting"
      ])

    "#{publisher()}'s stream: #{inspect(stream)}\n#{granted()}'s consumer: #{inspect(consumer)}"
  rescue
    error in [ExUnit.AssertionError, MatchError] ->
      "The server could not be read: #{Exception.message(error)}"
  end

  defp jet_stream_info(environment, subject) do
    script =
      @jet_stream_info
      |> String.replace("ENVIRONMENT_UID", get(environment, "{.metadata.uid}"))
      |> String.replace("SUBJECT", subject)

    output = operator_eval!(script)

    [json] = Regex.run(~r/^JET_STREAM_INFO (.+)$/m, output, capture: :all_but_first)
    Jason.decode!(json)
  end

  defp streams, do: status_list("production", "{.status.eventsStreams}")

  # When the operator found `stream` lost in production, or nil.
  defp lost_at(stream) do
    Enum.find_value(status_list("production", "{.status.eventsStreamsLost}"), fn
      %{"stream" => ^stream, "at" => at} -> at
      _other -> nil
    end)
  end

  defp status_list(environment, path) do
    case get(environment, path) do
      "" -> []
      json -> Jason.decode!(json)
    end
  end

  defp get(environment, path) do
    {output, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehosenvironment",
        environment,
        "-o",
        "jsonpath=#{path}"
      ])

    String.trim(output)
  end

  # How events-a's entries contract, or else the template's domain, opens a capability.
  defp opened(%{"contract" => "events-a.entries", "name" => "record_entry"}),
    do: %{"exposure" => "featured", "opened_by" => "contract"}

  defp opened(%{"contract" => "events-a.entries"}),
    do: %{"exposure" => "listed", "opened_by" => "contract"}

  defp opened(_capability), do: %{"exposure" => "listed", "opened_by" => "domain"}
end

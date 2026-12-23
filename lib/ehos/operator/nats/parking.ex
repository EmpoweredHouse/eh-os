defmodule Ehos.Operator.Nats.Parking do
  @moduledoc """
  The messages of an environment that a subscriber did not take (D-216): parked once JetStream
  stopped delivering them, listed in the environment's status, and delivered again or dropped when
  a person asks.

  A durable consumer delivers a message at most `Ehos.Operator.Nats.Streams`'s ten times. JetStream
  then publishes its `MAX_DELIVERIES` advisory, or its `MSG_TERMINATED` advisory for one the bus
  proxy terminated, and `EHOS_PARKING`, a stream of the account, keeps them. On each pass the
  operator reads the advisories after the one it recorded, gets each message from its stream by its
  sequence, and keeps a copy in `EHOS_PARKED`, on `$EHOS.PARKED.<stream>.<consumer>`, with its
  headers and what it knows of its parking. A message its stream no longer holds is recorded as
  lost.

  Every loss has a number in the status: advisories `EHOS_PARKING` discarded before the operator
  read them (`unseen`), and messages gone from their stream before they were copied, too large
  to copy, or that the operator could not tell from a message of a consumer of an earlier grant
  for 5 minutes, as it did not list the consumers of their stream (`lost`, with the reason). When
  `EHOS_PARKED` is full, the operator stops at that advisory (`full`) and copies nothing more until
  a person delivers again or drops what is parked. A copy too large for NATS to keep is recorded
  as lost, with that reason, and the pass goes on.

  A person's request is on the environment's object (`requests_field/0`), written by the governance
  plane: to deliver again, or to drop, one parked message or every one of a consumer. To deliver
  again, the operator publishes the copy on `<name>.again.<consumer>` in its publisher's stream,
  which only that durable consumer takes, with its own id in `Ehos-Parked-Id`, and deletes the
  copy. A pass does at most 100 messages of all requests together; the rest wait. A request to
  deliver again to a consumer no grant names any more is done with nothing delivered. A copy of a
  message published before the consumer's grant (D-226), that a consumer before the one in place
  parked, is not delivered: the request waits, and the status says why, for a person to drop it.
  The status names each request done (`handled`), so the governance plane leaves it out the next
  time it writes them.

  A copy delivered again takes room in its publisher's stream, which discards its oldest messages
  first (D-218): the operator publishes it only into half of the stream's free room and of the room
  of the oldest messages that every durable consumer of the stream has acknowledged, estimated from
  the stream's average message size. A request that does not fit, or whose copy
  NATS takes no more, waits, and the status says why (`waiting`). A pass that stops before a
  request keeps why the last pass said it waits.

  A copy that a pass published but could not delete is published again by a later pass, through
  the same room check; within the stream's window for repeats, NATS answers that it holds it
  already. Past the window, NATS takes it as new, and the subscriber gets the event twice, with its
  id, as the bus allows: its inbox drops the repeat. The copy passes the window when the next pass
  comes later, or when it waits for room, as after a restart, where no floor is remembered.

  The status lists the oldest parked messages of each durable consumer in turn, 100 in all, so
  that a consumer with many does not hide the others'. With more than 100 consumers that have
  parked messages, the turn starts one consumer later every 30 seconds, so that each has its row
  in the status for 100 of each such number of passes.
  """

  alias Ehos.Clock
  alias Ehos.Operator.Nats.JetStream
  alias Ehos.Operator.Nats.Streams

  @parking "EHOS_PARKING"
  @parked "EHOS_PARKED"
  @parked_subjects "$EHOS.PARKED.>"
  # An advisory is about 300 bytes: 10,000 of them fit 4 MiB.
  @parking_messages 10_000
  @parking_bytes 4 * 1024 * 1024
  # What the status lists of what is parked, lost and handled, as its schema holds it.
  @listed 100
  # How many advisories, and how many messages of all requests together, a pass takes: the rest
  # wait for the next one, 30 seconds later.
  @per_pass 100
  # #2167: how often the list's turn starts one consumer later, as often as a pass comes.
  @turn_seconds 30
  # What the status holds of the reason JetStream gives, as its schema does.
  @reason_bytes 1024
  # D-218: what a copy takes in its stream beyond its subject, headers and body, as JetStream's
  # file store keeps a message, rounded up.
  @record_bytes 64
  @no_room "If the operator delivers the message again now, the stream of the publisher drops " <>
             "a message that a subscriber has not taken. The request waits until the subscribers " <>
             "take more messages."
  @too_large "The message is larger than NATS takes now, so the operator cannot deliver it " <>
               "again. Drop the message."
  @before_grant "The message was published before the grant of the consumer that would take it, " <>
                  "so the operator does not deliver it again. Drop the message."
  @grant_unknown "The operator does not know yet since when the grant of the consumer is in " <>
                   "force, or when NATS made the consumer, so the message waits."
  # #2289: the most applications whose parked messages the status counts. Each count is an
  # application's name, at most 63 bytes, and its number: 256 of them add about 25 KB to the
  # object, within what `Ehos.Operator.Nats.Delivery.recorded/0` leaves free.
  @applications 256
  # #2531: how long, on the operator's clock, passes stop at advisories whose consumer's creation
  # they do not know, before they count those messages as lost and read on.
  @unknown_seconds 300
  @unknown_grant "The operator did not list the durable consumers of its stream for 5 minutes, so " <>
                   "it could not tell whether the consumer in place or one of an earlier grant " <>
                   "did not take the message. The message stays in the stream of its publisher " <>
                   "until the stream drops it."

  # What a pass takes for a value the last one did not record.
  @begun %{
    "readTo" => 0,
    "unseen" => 0,
    "full" => false,
    "count" => 0,
    "messages" => [],
    "lost" => [],
    "handled" => []
  }

  @typedoc "A durable consumer as `Ehos.Operator.Nats.Streams` makes it."
  @type consumer :: %{
          name: String.t(),
          stream: String.t(),
          event: String.t(),
          application: String.t(),
          engine_consumer: String.t(),
          grant: %{String.t() => String.t() | pos_integer()},
          since: DateTime.t() | {:refused, String.t()} | nil,
          ahead: DateTime.t() | nil
        }

  @typedoc """
  What the operator's pass knows of the environment's durable consumers: those in place, those a
  grant gives on a stream in the environment, the names a grant gives, those NATS refused to
  change to take what is delivered again, whether it made `EHOS_PARKED` this pass, what NATS said
  of each consumer in place and of its stream (`delivery`), which sets the room a copy delivered
  again may take (D-218), with how far each consumer in place that the pass did not make had
  acknowledged its stream by an earlier pass (`floors`), when NATS made each consumer in place
  that the pass did not make (`created`), the consumers of streams whose consumers the pass did
  not list (`unlisted`), and the monotonic time, in milliseconds, after which the pass begins
  nothing more (`deadline`), none if `nil`.
  """
  @type facts :: %{
          in_place: [consumer()],
          granted: [consumer()],
          wanted: [String.t()],
          unsettled: [String.t()],
          made: boolean(),
          delivery: [Ehos.Operator.Nats.Delivery.facts()],
          floors: %{String.t() => non_neg_integer()},
          created: %{String.t() => DateTime.t()},
          unlisted: [String.t()],
          purged: [String.t()],
          deadline: integer() | nil
        }

  @typedoc """
  What a pass leaves: the status to write, the messages it parked in this pass, what NATS refused or
  did not answer, and whether it stopped at its deadline.
  """
  @type result :: %{status: map(), parked: [map()], refused: [String.t()], late?: boolean()}

  @doc "The status field that records what is parked in the environment."
  @spec field() :: String.t()
  def field, do: "eventsParked"

  @doc "The spec field that holds a person's requests to deliver again or drop."
  @spec requests_field() :: String.t()
  def requests_field, do: "eventsParkedRequests"

  @doc "The streams of EHOS's own in each account: they hold no application's events."
  @spec streams() :: [String.t()]
  def streams, do: [@parking, @parked]

  @doc "The subjects the operator's user publishes on to park a message."
  @spec subjects() :: [String.t()]
  def subjects, do: [@parked_subjects]

  @doc "The bytes an account's storage holds for parking beyond `stream_max_bytes`, `EHOS_PARKED`'s."
  @spec storage(pos_integer()) :: pos_integer()
  def storage(stream_max_bytes) when is_integer(stream_max_bytes),
    do: stream_max_bytes + @parking_bytes

  @doc """
  The subject on which a message parked for the durable consumer `consumer` of `event` is
  delivered again: within its publisher's stream, and taken by that consumer alone.

      iex> Ehos.Operator.Nats.Parking.again_subject("billing.invoice_issued.v1", "office_sbilling")
      "billing.invoice_issued.v1.again.office_sbilling"
  """
  @spec again_subject(String.t(), String.t()) :: String.t()
  def again_subject(event, consumer), do: "#{event}.again.#{consumer}"

  @doc """
  The subject on which `EHOS_PARKED` keeps the copies parked for the durable consumer `consumer`.

      iex> Ehos.Operator.Nats.Parking.parked_subject(%{stream: "billing", name: "office_sbilling"})
      "$EHOS.PARKED.billing.office_sbilling"
  """
  @spec parked_subject(%{stream: String.t(), name: String.t()}) :: String.t()
  def parked_subject(%{stream: stream, name: name}), do: "$EHOS.PARKED.#{stream}.#{name}"

  @doc """
  The configurations of `EHOS_PARKING` and `EHOS_PARKED`: the advisories, kept up to 10,000, the
  oldest discarded first; the copies, with no maximum age, up to `stream_max_bytes`, refusing new
  ones when full.
  """
  @spec configs(pos_integer()) :: [map()]
  def configs(stream_max_bytes) do
    [
      %{
        "name" => @parking,
        "subjects" => [
          "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.>",
          "$JS.EVENT.ADVISORY.CONSUMER.MSG_TERMINATED.>"
        ],
        "retention" => "limits",
        "storage" => "file",
        "discard" => "old",
        "max_msgs" => @parking_messages,
        "max_bytes" => @parking_bytes,
        "num_replicas" => 1
      },
      %{
        "name" => @parked,
        "subjects" => [@parked_subjects],
        "retention" => "limits",
        "storage" => "file",
        "discard" => "new",
        "max_bytes" => stream_max_bytes,
        # As NATS answers it, so that a pass finds the limits kept.
        "max_msgs" => -1,
        "num_replicas" => 1
      }
    ]
  end

  @doc """
  Runs one pass over `connection`, an account's, for `environment`, the `EhosEnvironment` as the
  API server returned it, with what the pass knows of its durable consumers, `facts`, at `now`:
  the requests and the advisories, either first as the pass's time says (#2307), then the list. It
  stops at the first request NATS does not answer, or once its deadline passed (#2287), and the
  status keeps what the pass did until then.
  """
  @spec pass(pid(), map(), facts(), DateTime.t()) :: result()
  def pass(connection, environment, %{in_place: consumers} = facts, now) do
    requests = get_in(environment, ["spec", requests_field()]) || []
    by_name = Map.new(consumers, &{&1.name, &1})
    # An advisory is copied for a consumer a grant names, also one NATS has not made again yet.
    granted = Map.new(Map.get(facts, :granted, consumers), &{&1.name, &1})

    environment
    |> get_in(["status", field()])
    |> begun(facts)
    |> Map.put(:asked, for(%{"id" => id} when is_binary(id) <- requests, do: id))
    |> first_steps(
      &requests_done(&1, connection, requests, by_name),
      &advisories_read(&1, connection, granted, DateTime.truncate(now, :second)),
      now
    )
    |> step(&listed(&1, connection, now))
    |> result()
  end

  # #2307: on a slow NATS, requests that wait would keep the advisories unread until their store
  # dropped them, and advisories many would keep people's requests waiting: either goes first, by
  # the pass, so that both move on. While the store of parked messages is full, the requests go
  # first, as a drop makes room for what the advisories park.
  defp first_steps(pass, requests, advisories, now) do
    if pass.full or :erlang.phash2(now, 2) == 0,
      do: pass |> step(requests) |> step(advisories),
      else: pass |> step(advisories) |> step(requests)
  end

  # What the last pass recorded, each value that is not there as none. A stream of parked messages
  # made this pass holds none of what was listed.
  defp begun(previous, %{wanted: wanted, made: made?} = facts) do
    previous =
      if made?, do: Map.drop(previous || %{}, ["messages", "count", "counts"]), else: previous

    recorded = Map.merge(@begun, previous || %{}, fn _key, none, value -> value || none end)

    %{
      read_to: recorded["readTo"],
      since: recorded["advisoriesSince"],
      unseen: recorded["unseen"],
      unknown_since: at(recorded["unknownSince"]),
      unknown_lost?: false,
      full: recorded["full"],
      count: recorded["count"],
      # #2289: nil until a pass counts them, so that the console counts the messages listed.
      counts: (previous || %{})["counts"],
      # D-226: a consumer made again for a later grant holds none of the copies listed.
      messages:
        Enum.reject(recorded["messages"], &(&1["consumer"] in Map.fetch!(facts, :purged))),
      lost: recorded["lost"],
      handled: recorded["handled"],
      waiting: [],
      # #2302: why the last pass said each request waits, kept for those this pass does not reach.
      # A stream of parked messages made again holds none of the copies a reason names.
      waited: if(made?, do: [], else: Enum.filter(previous["waiting"] || [], &is_map/1)),
      reached: MapSet.new(),
      rooms: %{},
      delivery: Map.fetch!(facts, :delivery),
      granted: Map.fetch!(facts, :granted),
      parked: [],
      # #2307: the first sequence this pass parked at, none until it parks one.
      parked_from: nil,
      refused: [],
      halted: false,
      late?: false,
      deadline: Map.fetch!(facts, :deadline),
      floors: Map.fetch!(facts, :floors),
      created: Map.fetch!(facts, :created),
      unlisted: Map.fetch!(facts, :unlisted),
      budget: @per_pass,
      wanted: wanted,
      unsettled: Map.get(facts, :unsettled, [])
    }
  end

  defp step(%{halted: true} = pass, _fun), do: pass
  defp step(pass, fun), do: if(late?(pass), do: late(pass), else: fun.(pass))

  # #2287: a pass begins nothing once its deadline passed, also inside a request or a consumer's
  # share of the list, and the next one goes on from there.
  defp late?(%{deadline: deadline}), do: past?(deadline)

  defp past?(nil), do: false
  defp past?(deadline), do: Clock.current().monotonic_ms() >= deadline

  defp late(pass), do: %{pass | late?: true, halted: true}

  defp result(pass) do
    status =
      %{
        "readTo" => pass.read_to,
        "unseen" => pass.unseen,
        "full" => pass.full,
        "count" => pass.count,
        "messages" => Enum.take(pass.messages, @listed),
        "lost" => Enum.take(pass.lost, -@listed),
        "handled" => Enum.take(pass.handled, -@listed),
        "waiting" => Enum.take(Enum.reverse(pass.waiting) ++ waited(pass), @listed)
      }
      |> maybe_put("advisoriesSince", pass.since)
      |> maybe_put("unknownSince", pass.unknown_since && DateTime.to_iso8601(pass.unknown_since))
      |> maybe_put("counts", pass.counts)

    %{
      status: status,
      parked: Enum.reverse(pass.parked),
      refused: Enum.reverse(pass.refused),
      late?: pass.late?
    }
  end

  # #2302: why a request the pass did not reach waits, as the last pass said, while it is asked for.
  # One the pass reached says why it waits now, if it does.
  defp waited(pass),
    do:
      Enum.filter(
        pass.waited,
        &(&1["id"] in pass.asked and not MapSet.member?(pass.reached, &1["id"]))
      )

  # A NATS that does not answer stops the pass; a refusal is said, and the pass goes on.
  defp failed(pass, message),
    do: %{
      pass
      | refused: [message | pass.refused],
        halted: pass.halted or JetStream.unanswered?(message)
    }

  ## Requests

  defp requests_done(pass, connection, requests, by_name) do
    requests
    |> Enum.filter(&(is_map(&1) and is_binary(&1["id"]) and &1["id"] not in pass.handled))
    |> Enum.reduce_while(pass, fn request, pass ->
      cond do
        pass.halted or pass.budget <= 0 -> {:halt, pass}
        late?(pass) -> {:halt, late(pass)}
        true -> {:cont, request_ended(pass, connection, request, by_name)}
      end
    end)
  end

  # #2302: a request the pass stopped in, as when NATS did not answer it or the pass's time ran out,
  # keeps why it waited before.
  defp request_ended(pass, connection, request, by_name) do
    done = request_done(pass, connection, request, by_name)
    if done.halted, do: done, else: %{done | reached: MapSet.put(done.reached, request["id"])}
  end

  # Delivering again to a consumer no grant names any more would take nothing: the request is
  # done, and its copies stay for a person to drop. One a grant names that is not in place this
  # pass waits for it.
  defp request_done(
         pass,
         _connection,
         %{"action" => "deliver", "consumer" => consumer} = request,
         by_name
       )
       when not is_map_key(by_name, consumer) do
    if consumer in pass.wanted,
      do: pass,
      else: %{pass | handled: pass.handled ++ [request["id"]]}
  end

  # A consumer NATS refused to change to take what is delivered again would not see it: the
  # request waits for a pass that changes it.
  defp request_done(pass, connection, request, by_name) do
    cond do
      request["action"] == "drop" and not is_integer(request["sequence"]) and
          is_binary(request["consumer"]) ->
        copies_dropped(pass, connection, request, 1)

      request["action"] != "deliver" ->
        targets_requested(pass, connection, request, by_name)

      request["consumer"] in pass.unsettled ->
        pass

      true ->
        {room, pass} = room(pass, by_name[request["consumer"]].stream)
        delivered_into(room, pass, connection, request, by_name)
    end
  end

  # A request to deliver again into a stream with no room for a copy reads only whether a copy is
  # left, and waits while one is (D-218): its pass's budget is not spent on copies it cannot
  # publish.
  defp delivered_into(0, pass, connection, request, _by_name) do
    pass = %{pass | budget: pass.budget - 1}

    case targets(connection, request, {1, pass.deadline}) do
      :late ->
        late(pass)

      {:ok, [], true} ->
        request_left({pass, :done}, request["id"], true)

      {:ok, _left, _complete?} ->
        request_left({pass, {:waits, %{"reason" => @no_room}}}, request["id"], true)

      {:error, message} ->
        failed(pass, message)
    end
  end

  defp delivered_into(_room, pass, connection, %{"sequence" => sequence} = request, by_name)
       when is_integer(sequence),
       do: targets_requested(pass, connection, request, by_name)

  defp delivered_into(_room, pass, connection, request, by_name),
    do: copies_delivered(pass, connection, {request, by_name}, 1)

  # A request to deliver again all of a consumer's copies reads them one at a time, and stops at
  # the first that waits: it spends the budget on the copies it read, and leaves the rest of the
  # pass's budget to the requests after it, such as a drop.
  defp copies_delivered(%{budget: budget} = pass, _connection, {request, _by_name}, _from)
       when budget <= 0,
       do: request_left({pass, :done}, request["id"], false)

  # A request cut short by the pass's deadline stays for the next pass.
  defp copies_delivered(pass, connection, asked, from) do
    if late?(pass),
      do: late(pass),
      else: copy_read(pass, connection, asked, from)
  end

  defp copy_read(pass, connection, {request, _by_name} = asked, from) do
    subject = "$EHOS.PARKED.*.#{request["consumer"]}"

    connection
    |> JetStream.message(@parked, %{"seq" => from, "next_by_subj" => subject})
    |> copy_delivered(%{pass | budget: pass.budget - 1}, connection, asked)
  end

  defp copy_delivered({:ok, nil}, pass, _connection, {request, _by_name}),
    do: request_left({pass, :done}, request["id"], true)

  defp copy_delivered({:ok, copy}, pass, connection, asked) do
    if seen?(pass, copy["seq"]),
      do: copy_redelivered(pass, connection, copy, asked),
      else: copy_delivered({:ok, nil}, pass, connection, asked)
  end

  defp copy_delivered({:error, message}, pass, _connection, _asked), do: failed(pass, message)

  defp copy_redelivered(pass, connection, copy, {request, by_name} = asked) do
    case delivered(pass, connection, copy, by_name) do
      {:ok, pass} ->
        copies_delivered(unlisted(pass, copy["seq"]), connection, asked, copy["seq"] + 1)

      {:waits, why, pass} ->
        request_left({pass, {:waits, why}}, request["id"], true)

      {:error, message, pass} ->
        failed(pass, message)

      {:error, message} ->
        failed(pass, message)
    end
  end

  # #2307: a copy this pass parked, after the advisories went first, is not one the person saw; nor
  # is any after it.
  defp seen?(%{parked_from: nil}, _seq), do: true
  defp seen?(%{parked_from: from}, seq), do: seq < from

  # A request to drop all of a consumer's copies reads one and drops it before the next, as one to
  # deliver them again does: a pass whose time runs out has dropped what it read (#2287).
  defp copies_dropped(%{budget: budget} = pass, _connection, request, _from) when budget <= 0,
    do: request_left({pass, :done}, request["id"], false)

  defp copies_dropped(pass, connection, request, from) do
    if late?(pass),
      do: late(pass),
      else: copy_dropped(pass, connection, request, from)
  end

  defp copy_dropped(pass, connection, request, from) do
    subject = "$EHOS.PARKED.*.#{request["consumer"]}"

    with {:ok, %{"seq" => seq}} <-
           JetStream.message(connection, @parked, %{"seq" => from, "next_by_subj" => subject}),
         true <- seen?(pass, seq),
         :ok <- JetStream.delete_message(connection, @parked, seq) do
      pass = %{unlisted(pass, seq) | budget: pass.budget - 1}
      copies_dropped(pass, connection, request, seq + 1)
    else
      {:ok, nil} -> request_left({pass, :done}, request["id"], true)
      # #2307: only those this pass parked are left, which the person did not see.
      false -> request_left({pass, :done}, request["id"], true)
      {:error, message} -> failed(pass, message)
    end
  end

  defp targets_requested(pass, connection, request, by_name) do
    case targets(connection, request, {pass.budget, pass.deadline}) do
      :late ->
        late(pass)

      {:ok, sequences, complete?} ->
        pass
        |> targets_done(connection, {request["action"], sequences}, by_name)
        |> read_spent(pass.budget, length(sequences))
        |> request_left(request["id"], complete?)

      {:error, message} ->
        failed(pass, message)
    end
  end

  # A request spends the budget for each copy it read, not only for those it did: one that waits
  # or is refused part of the way read the rest too.
  defp read_spent({pass, left}, budget, read),
    do: {%{pass | budget: min(pass.budget, budget - read)}, left}

  # A request whose targets were all done is done; one with a target refused stays for the next
  # pass, and one with a target that cannot be done now waits, with why (D-218).
  defp request_left({pass, :done}, id, true), do: %{pass | handled: pass.handled ++ [id]}
  defp request_left({pass, :done}, _id, false), do: pass
  defp request_left({pass, :refused}, _id, _complete?), do: pass

  # A request that waits spent the budget for the copy it read. Why it waits names the copy, when
  # one copy alone stops it.
  defp request_left({pass, {:waits, why}}, id, _complete?),
    do: %{pass | waiting: [Map.put(why, "id", id) | pass.waiting]}

  # How the targets went: all done, one refused, or one that waits, which stops the rest.
  defp targets_done(pass, connection, {action, sequences}, by_name) do
    Enum.reduce_while(sequences, {pass, :done}, fn sequence, {pass, :done} ->
      if late?(pass),
        do: {:halt, {late(pass), :refused}},
        else: target_step(pass, connection, {action, sequence}, by_name)
    end)
  end

  defp target_step(pass, connection, {_action, sequence} = target, by_name) do
    case target_done(pass, connection, target, by_name) do
      {:ok, pass} -> {:cont, {%{unlisted(pass, sequence) | budget: pass.budget - 1}, :done}}
      {:waits, why, pass} -> {:halt, {pass, {:waits, why}}}
      {:error, message, pass} -> {:halt, {failed(pass, message), :refused}}
      {:error, message} -> {:halt, {failed(pass, message), :refused}}
    end
  end

  # One message, or up to a pass's worth of a consumer's, and whether that is all of them.
  # A person may act on the consumers of the applications they deploy alone, and the governance
  # plane checked the consumer named: a sequence that is another consumer's is not taken, nor a
  # copy other than the one the request names (`named?/2`).
  defp targets(connection, %{"sequence" => sequence} = request, _limits)
       when is_integer(sequence) do
    case JetStream.message(connection, @parked, %{"seq" => sequence}) do
      {:ok, %{"subject" => "$EHOS.PARKED." <> _rest} = copy} ->
        if named?(copy, request),
          do: {:ok, [sequence], true},
          else: {:ok, [], true}

      {:ok, _none} ->
        {:ok, [], true}

      {:error, message} ->
        {:error, message}
    end
  end

  defp targets(connection, %{"consumer" => consumer}, limits) when is_binary(consumer) do
    subject = "$EHOS.PARKED.*.#{consumer}"
    sequences(connection, {subject, limits}, 1, [])
  end

  defp targets(_connection, _request, _limits), do: {:ok, [], true}

  # The copy is the request's consumer's and, when the request names one (#2130), the copy the
  # governance plane listed: a stream made again counts its sequences from 1, and another copy can
  # take a sequence a request was written for. A request written before it names none.
  defp named?(%{"subject" => subject, "headers" => headers}, %{"consumer" => consumer} = request) do
    headers = Map.new(headers)

    subject |> String.split(".") |> List.last() == consumer and
      same?(request, "parkedId", headers["Ehos-Parked-Id"] || "") and
      same?(request, "parkedAt", time(headers["Ehos-Parked-At"]))
  end

  defp same?(request, key, _held) when not is_map_key(request, key), do: true
  defp same?(request, "parkedAt", held), do: time(request["parkedAt"]) == held
  defp same?(request, key, held), do: request[key] == held

  defp sequences(_connection, {_subject, {budget, _deadline}}, _from, taken)
       when length(taken) >= budget,
       do: {:ok, Enum.reverse(taken), false}

  defp sequences(connection, {_subject, {_budget, deadline}} = wanted, from, taken) do
    if past?(deadline), do: :late, else: sequence_read(connection, wanted, from, taken)
  end

  defp sequence_read(connection, {subject, _limits} = wanted, from, taken) do
    case JetStream.message(connection, @parked, %{"seq" => from, "next_by_subj" => subject}) do
      {:ok, nil} -> {:ok, Enum.reverse(taken), true}
      {:ok, %{"seq" => seq}} -> sequences(connection, wanted, seq + 1, [seq | taken])
      {:error, message} -> {:error, message}
    end
  end

  defp target_done(pass, connection, {"drop", sequence}, _by_name) do
    with :ok <- JetStream.delete_message(connection, @parked, sequence), do: {:ok, pass}
  end

  defp target_done(pass, connection, {"deliver", sequence}, by_name) do
    case JetStream.message(connection, @parked, %{"seq" => sequence}) do
      {:ok, nil} -> {:ok, pass}
      {:ok, copy} -> delivered(pass, connection, copy, by_name)
      {:error, message} -> {:error, message}
    end
  end

  defp target_done(pass, _connection, _target, _by_name), do: {:ok, pass}

  # The request's consumer is in place (`request_done/4`), and the copy is its own (`targets/3`).
  # The copy is published only into the room its stream has (D-218), and takes it once the stream
  # kept it. A stream that has no room for a copy takes no more this pass.
  defp delivered(pass, connection, %{"subject" => subject} = copy, by_name) do
    consumer = subject |> String.split(".") |> List.last()
    granted = Map.fetch!(by_name, consumer)

    case granted(copy, granted, pass.created) do
      :granted -> delivered_within(pass, connection, copy, granted)
      reason -> {:waits, %{"reason" => reason, "sequence" => copy["seq"]}, pass}
    end
  end

  # #2476: a copy of a message published before the consumer's grant, which NATS kept in
  # `EHOS_PARKED` before it made the consumer in place, is of a grant revoked since: one a consumer
  # deleted with its grant left, or one parked before the pass made the consumer again. The
  # consumer of a later grant does not take it. A consumer made before its grant's time takes such
  # messages itself, and gets its own copies of them, as `revoked/4` parks them. Both times are
  # NATS's. A copy without them, or a consumer whose time the operator refused or whose creation it
  # does not know, waits.
  defp granted(copy, %{since: %DateTime{} = since, name: name}, created) do
    with {:ok, published, _offset} <-
           DateTime.from_iso8601(header(copy, "Ehos-Parked-Published-At") || ""),
         true <- DateTime.before?(published, since),
         %DateTime{} = made <- Map.get(created, name),
         {:ok, parked, _offset} <- DateTime.from_iso8601(copy["time"] || "") do
      if DateTime.before?(parked, made), do: @before_grant, else: :granted
    else
      false -> :granted
      _unknown -> @grant_unknown
    end
  end

  defp granted(_copy, %{since: {:refused, _message}}, _created), do: @grant_unknown
  defp granted(_copy, _consumer, _created), do: :granted

  defp header(%{"headers" => headers}, name), do: headers |> Map.new() |> Map.get(name)
  defp header(_copy, _name), do: nil

  defp delivered_within(pass, connection, copy, %{name: consumer, event: event, stream: stream}) do
    again = %{subject: again_subject(event, consumer), headers: again(copy, consumer)}
    size = stored(again, copy["data"])
    {room, pass} = room(pass, stream)

    if fits?(room, size),
      do:
        connection
        |> JetStream.publish(again.subject, copy["data"], again.headers)
        |> delivered_again(connection, copy, taken(pass, stream, size), pass),
      else: {:waits, %{"reason" => @no_room}, %{pass | rooms: Map.put(pass.rooms, stream, 0)}}
  end

  # A repeat is this copy, published by a pass that did not delete it: it was delivered. A copy
  # NATS takes no more, after its largest message was lowered, waits for a person to drop it.
  defp delivered_again({result, _seq}, connection, copy, taken, _pass)
       when result in [:ok, :duplicate] do
    case JetStream.delete_message(connection, @parked, copy["seq"]) do
      :ok -> {:ok, taken}
      {:error, message} -> {:error, message, taken}
    end
  end

  defp delivered_again({:error, message}, _connection, copy, _taken, pass) do
    if JetStream.too_large?(message),
      do: {:waits, %{"reason" => @too_large, "sequence" => copy["seq"]}, pass},
      else: {:error, message}
  end

  defp taken(pass, stream, size),
    do: %{pass | rooms: Map.update!(pass.rooms, stream, &less(&1, size))}

  ## Room in a publisher's stream (D-218)

  # What a copy takes in its stream: its subject, headers and body, and JetStream's record.
  defp stored(%{subject: subject, headers: headers}, data) do
    header_bytes =
      Enum.reduce(headers, 0, fn {k, v}, sum -> sum + byte_size(k) + byte_size(v) + 4 end)

    byte_size(subject) + header_bytes + byte_size(data) + @record_bytes
  end

  defp fits?(:unlimited, _size), do: true
  defp fits?(room, size), do: size <= room

  defp less(:unlimited, _size), do: :unlimited
  defp less(room, size), do: max(room - size, 0)

  # The room of `stream`, read once a pass from what the pass read of it and of its consumers.
  defp room(%{rooms: rooms} = pass, stream) when is_map_key(rooms, stream),
    do: {rooms[stream], pass}

  defp room(pass, stream) do
    room = stream_room(stream, pass.delivery, {pass.granted, pass.floors})
    {room, %{pass | rooms: Map.put(pass.rooms, stream, room)}}
  end

  # Half of the free bytes of the stream and of the bytes of its messages that every durable
  # consumer of it acknowledged, from its average message size: the half kept back covers the
  # estimate, and what the publisher writes after the pass read the stream. A consumer a grant
  # names whose state NATS did not give this pass may have acknowledged none, so its stream's room
  # is half its free bytes alone, unless an earlier pass recorded how far it had acknowledged
  # (#2297). A stream the pass read nothing of has none.
  defp stream_room(stream, delivery, {granted, recorded}) do
    read = Enum.filter(delivery, &(&1.stream == stream))
    info = Enum.find_value(read, & &1.stream_info)
    now = Map.new(read, &{&1.name, get_in(&1.consumer, ["ack_floor", "stream_seq"]) || 0})

    floors =
      for %{stream: ^stream, name: name} <- granted,
          do: Map.get(now, name, recorded_floor(recorded, name, info))

    room_of(info, floors)
  end

  # A recorded floor past the stream's last message is of a stream since made again, whose
  # sequences count from 1: it says nothing of this one.
  defp recorded_floor(recorded, name, %{"state" => %{"last_seq" => last}})
       when is_integer(last) do
    case Map.get(recorded, name) do
      floor when is_integer(floor) and floor <= last -> floor
      _none -> nil
    end
  end

  defp recorded_floor(_recorded, _name, _info), do: nil

  defp room_of(%{"config" => config, "state" => state}, [_ | _] = floors) do
    if nil in floors,
      do: half(free(config, state)),
      else: half(more(free(config, state), acknowledged(state, Enum.min(floors))))
  end

  defp room_of(_nothing_read, _floors), do: 0

  defp free(%{"max_bytes" => max}, state) when is_integer(max) and max > 0,
    do: max(max - (state["bytes"] || 0), 0)

  defp free(%{"max_bytes" => max}, _state) when is_integer(max), do: :unlimited
  defp free(_config, _state), do: 0

  defp more(:unlimited, _bytes), do: :unlimited
  defp more(free, bytes), do: free + bytes

  defp half(:unlimited), do: :unlimited
  defp half(bytes), do: div(bytes, 2)

  # The messages from the stream's first to the lowest acknowledgement floor of its consumers.
  defp acknowledged(%{"bytes" => bytes, "messages" => messages, "first_seq" => first}, floor)
       when is_integer(bytes) and is_integer(messages) and messages > 0 and is_integer(first) do
    taken = min(max(floor - first + 1, 0), messages)
    taken * div(bytes, messages)
  end

  defp acknowledged(_state, _floor), do: 0

  # The headers the bus proxy reads, the message's own id in `Ehos-Parked-Id`, and a JetStream id
  # of this copy: a stream takes a second message with an id it saw in its last 2 minutes as a
  # repeat and keeps nothing, so the message's own id would lose a copy delivered again to a
  # second consumer, or again after a second parking, while this one keeps a retry from
  # delivering it twice. When JetStream stored the copy, to the nanosecond, tells it from a copy
  # of a stream made again, whose sequences count from 1.
  defp again(%{"seq" => seq, "headers" => headers} = copy, consumer) do
    headers
    |> Enum.reject(fn {key, _value} ->
      key == "Nats-Msg-Id" or
        (String.starts_with?(key, "Ehos-Parked-") and key != "Ehos-Parked-Id")
    end)
    |> Kernel.++([{"Nats-Msg-Id", "#{@parked}.#{seq}.#{consumer}.#{copy["time"]}"}])
  end

  defp unlisted(pass, sequence),
    do: %{pass | messages: Enum.reject(pass.messages, &(&1["sequence"] == sequence))}

  ## Advisories

  # Whether the store is full is known again once a copy is kept or refused; a pass NATS stopped
  # before that keeps what the last one knew.
  defp advisories_read(pass, connection, by_name, now) do
    read =
      case JetStream.stream_info(connection, @parking) do
        {:ok, nil} ->
          %{pass | full: false}

        {:ok, %{"state" => state} = info} ->
          pass = since(%{pass | full: false}, info["created"])
          from_parking(pass, connection, state, {by_name, now})

        {:error, message} ->
          failed(pass, message)
      end

    if read.halted and not read.full, do: %{read | full: pass.full}, else: read
  end

  # A stream of advisories made again, as after a lost volume or by a pass that stopped before it
  # parked, counts from its first again: its creation is not the one the status recorded.
  defp since(%{since: recorded} = pass, created) when recorded in [nil, created],
    do: %{pass | since: created}

  defp since(pass, created), do: %{pass | since: created, read_to: 0, unknown_since: nil}

  defp from_parking(pass, connection, state, context) do
    first = state["first_seq"] || 0
    last = state["last_seq"] || 0

    # A stream made again, as after a lost volume, counts from 1 again.
    pass = if pass.read_to > last, do: %{pass | read_to: 0, unknown_since: nil}, else: pass

    pass =
      if last >= first and first > pass.read_to + 1 and state["messages"] not in [nil, 0],
        do: %{
          pass
          | unseen: pass.unseen + first - pass.read_to - 1,
            read_to: first - 1,
            unknown_since: nil
        },
        else: pass

    upto = min(last, pass.read_to + @per_pass)

    (pass.read_to + 1)..upto//1
    |> Enum.reduce_while(pass, fn sequence, pass ->
      with false <- late?(pass),
           {:ok, pass} <- advisory_taken(pass, connection, sequence, context) do
        {:cont, advanced(pass, sequence)}
      else
        true -> {:halt, late(pass)}
        {:stop, pass} -> {:halt, pass}
      end
    end)
    |> read_all(last)
  end

  # #2531: a pass that read every advisory ends a wait, so that a later one waits anew.
  defp read_all(%{read_to: read_to} = pass, last) when read_to >= last,
    do: %{pass | unknown_since: nil, unknown_lost?: false}

  defp read_all(pass, _last), do: pass

  defp advisory_taken(pass, connection, sequence, context) do
    case JetStream.message(connection, @parking, %{"seq" => sequence}) do
      {:ok, nil} -> {:ok, pass}
      {:ok, %{"data" => data}} -> advised(pass, connection, Jason.decode(data), context)
      {:error, message} -> {:stop, failed(pass, message)}
    end
  end

  defp advised(
         pass,
         connection,
         {:ok, %{"stream" => stream, "consumer" => name, "stream_seq" => seq} = advisory},
         {by_name, now}
       ) do
    # A consumer no grant names any more: nothing would take it again. #2307: one whose stream's
    # consumers the pass did not list is copied: the stream is there.
    case by_name do
      %{^name => consumer} -> copied(pass, connection, {stream, seq, advisory, consumer}, now)
      %{} -> {:ok, pass}
    end
  end

  defp advised(pass, _connection, _unreadable, _context), do: {:ok, pass}

  defp copied(pass, connection, {stream, seq, advisory, consumer}, now) do
    case JetStream.message(connection, stream, %{"seq" => seq}) do
      {:ok, nil} ->
        {:ok, %{pass | lost: pass.lost ++ [lost(consumer, seq, now)]}}

      # A stream made again counts from 1: a message at the advisory's sequence published after
      # it, or of another event, is not the one the consumer did not take. D-226: one an older
      # consumer took, before the grant of the consumer NATS holds now, is not parked.
      {:ok, message} ->
        decided(pass, connection, {message, advisory, consumer, seq}, now)

      {:error, message} ->
        {:stop, failed(pass, message)}
    end
  end

  # #2531: a message the pass cannot tell from one of an older consumer, as it did not list the
  # consumer, waits for a pass that does. The advisories after it wait too, as their store keeps
  # one place read; so that a stream not listed for long does not hold them all, the passes stop
  # for 5 minutes from the first stop, and then count such messages as lost, with why, until an
  # advisory is decided again.
  defp decided(pass, connection, {message, advisory, consumer, _seq} = advised, now) do
    case revoked(message, advisory, consumer, pass) do
      :revoked -> {:ok, pass}
      :unknown -> unknown(pass, advised, now)
      :current -> current(pass, connection, advised, now)
    end
  end

  defp unknown(%{unknown_since: nil} = pass, _advised, now),
    do: {:stop, %{pass | unknown_since: now}}

  defp unknown(pass, {message, _advisory, consumer, seq}, now) do
    waited = DateTime.diff(now, pass.unknown_since)

    cond do
      # A clock that went back starts the wait again.
      waited < 0 ->
        {:stop, %{pass | unknown_since: now}}

      waited < @unknown_seconds ->
        {:stop, pass}

      true ->
        lost = unknown_lost(message, consumer, seq, now)
        {:ok, %{pass | lost: pass.lost ++ [lost], unknown_lost?: true}}
    end
  end

  defp unknown_lost(message, consumer, seq, now) do
    headers = Map.new(message["headers"] || [])

    consumer
    |> lost(seq, now)
    |> Map.put("reason", @unknown_grant)
    |> maybe_put("id", headers["Ehos-Parked-Id"] || headers["Nats-Msg-Id"])
    |> maybe_put("publishedAt", time(message["time"]))
  end

  # An advisory decided ends the wait at one whose consumer's creation was not known; one counted
  # as lost for it keeps the wait's start, so that the next such advisory is counted at once.
  defp advanced(%{unknown_lost?: true} = pass, sequence),
    do: %{pass | read_to: sequence, unknown_lost?: false}

  defp advanced(pass, sequence), do: %{pass | read_to: sequence, unknown_since: nil}

  defp current(pass, connection, {message, advisory, consumer, seq}, now) do
    if advised?(message, advisory, consumer),
      do: kept(pass, connection, {message, advisory, consumer}, now),
      else: {:ok, %{pass | lost: pass.lost ++ [lost(consumer, seq, now)]}}
  end

  # A message published before the consumer's grant is of an older consumer, unless NATS says it
  # made the consumer it holds now before it gave the advisory: a consumer kept in place from
  # before its grant's time takes such messages itself. A consumer the pass made, or that NATS
  # gave no creation time of, starts at its grant; one not in place is of an older grant. One of
  # a stream the pass did not list may be either (#2531).
  defp revoked(message, advisory, %{since: %DateTime{} = since} = consumer, pass) do
    with {:ok, published, _offset} <- DateTime.from_iso8601(message["time"] || ""),
         true <- DateTime.before?(published, since) do
      older(advisory, consumer, pass)
    else
      _after_or_unknown -> :current
    end
  end

  # D-228: a consumer made again for a grant ahead of the operator's clock is made at that time,
  # which the pass refuses all the same. D-231: NATS starts it at the remake, so that every
  # message it takes comes before that time, and only when NATS made it tells them apart.
  defp revoked(
         message,
         advisory,
         %{since: {:refused, _}, ahead: %DateTime{} = at} = consumer,
         pass
       ),
       do: revoked(message, advisory, %{consumer | since: at}, pass)

  defp revoked(_message, _advisory, _consumer, _pass), do: :current

  defp older(advisory, %{name: name}, pass) do
    case Map.fetch(pass.created, name) do
      {:ok, made} -> if older?(advisory, made), do: :revoked, else: :current
      :error -> if name in pass.unlisted, do: :unknown, else: :revoked
    end
  end

  defp older?(advisory, made) do
    case DateTime.from_iso8601(advisory["timestamp"] || "") do
      {:ok, advised, _offset} -> DateTime.before?(advised, made)
      {:error, _reason} -> true
    end
  end

  defp advised?(message, advisory, consumer) do
    subject? = message["subject"] in [consumer.event, "#{consumer.event}.again.#{consumer.name}"]

    subject? and
      case {DateTime.from_iso8601(message["time"] || ""),
            DateTime.from_iso8601(advisory["timestamp"] || "")} do
        {{:ok, published, _}, {:ok, advised, _}} -> DateTime.compare(published, advised) != :gt
        _unknown -> true
      end
  end

  defp kept(pass, connection, {message, advisory, consumer}, now) do
    headers = parked_headers(message, advisory, consumer, now)
    subject = parked_subject(consumer)

    case JetStream.publish(connection, subject, message["data"], headers) do
      # Parked by a pass whose status was not written: listed once, from the stream.
      {:duplicate, _sequence} ->
        {:ok, pass}

      # Listed by `listed/2`, after the older copies the list does not hold yet.
      {:ok, sequence} ->
        entry = entry(sequence, consumer, Map.new(headers))
        {:ok, %{pass | parked: [entry | pass.parked], parked_from: pass.parked_from || sequence}}

      # #2124: a copy NATS can never keep is recorded as lost, with why, so that the advisories
      # after it are read; one it may keep later stops the pass at this advisory. The lost entry
      # says it: the streams are made, and nothing is tried again.
      {:error, refusal} ->
        if JetStream.too_large?(refusal) do
          lost = Map.put(lost(consumer, message["seq"], now), "reason", reason(refusal))
          {:ok, %{pass | lost: pass.lost ++ [lost]}}
        else
          {:stop, %{failed(pass, refusal) | full: full?(refusal)}}
        end
    end
  end

  # JetStream refuses a message past a stream's limits, or past the account's.
  defp full?(refusal),
    do: refusal =~ ~r/maximum (bytes|messages)|resource limits|insufficient (storage )?resources/i

  # The message's own headers, its id kept apart from JetStream's, so that copies of one message
  # parked for two consumers are not taken as one; and what is known of its parking. A message
  # delivered again has its id there already.
  defp parked_headers(message, advisory, consumer, now) do
    {ids, rest} =
      Enum.split_with(message["headers"], fn {key, _} ->
        key == "Nats-Msg-Id" or String.starts_with?(key, "Ehos-Parked-")
      end)

    # A copy delivered again carries an id of its own; the message's stays in Ehos-Parked-Id.
    id =
      Enum.find_value(ids, fn {key, value} -> key == "Ehos-Parked-Id" && value end) ||
        Enum.find_value(ids, fn {key, value} -> key == "Nats-Msg-Id" && value end)

    rest ++
      Enum.reject(
        [
          # One copy of a message for a consumer, if a pass parks it again before its status
          # records that it did; when it was published tells it from a message of a stream made
          # again, whose sequences count from 1.
          {"Nats-Msg-Id",
           "#{advisory["stream"]}.#{message["seq"]}.#{consumer.name}.#{message["time"]}"},
          {"Ehos-Parked-Id", id},
          {"Ehos-Parked-Published-At", message["time"]},
          {"Ehos-Parked-At", DateTime.to_iso8601(now)},
          {"Ehos-Parked-Deliveries", to_string(advisory["deliveries"] || 0)},
          {"Ehos-Parked-Reason", reason(advisory["reason"])},
          {"Ehos-Parked-Application", consumer.application},
          {"Ehos-Parked-Event", consumer.event},
          {"Ehos-Parked-Engine-Consumer", consumer.engine_consumer}
        ],
        fn {_key, value} -> value in [nil, ""] end
      )
  end

  # The bus proxy's user writes the reason a message was terminated: what reaches a header and the
  # status is printable ASCII, within what the status's schema holds.
  defp reason(reason) when is_binary(reason) do
    printable = String.replace(reason, ~r/[^\x20-\x7E]/, "?")
    binary_part(printable, 0, min(byte_size(printable), @reason_bytes))
  end

  defp reason(_none), do: nil

  defp entry(sequence, consumer, headers) do
    %{
      "sequence" => sequence,
      "consumer" => consumer.name,
      "application" => consumer.application,
      "event" => consumer.event,
      "engineConsumer" => consumer.engine_consumer,
      "id" => headers["Ehos-Parked-Id"] || "",
      "parkedAt" => headers["Ehos-Parked-At"],
      "deliveries" => String.to_integer(headers["Ehos-Parked-Deliveries"] || "0")
    }
    |> maybe_put("publishedAt", time(headers["Ehos-Parked-Published-At"]))
    |> maybe_put("reason", headers["Ehos-Parked-Reason"])
  end

  defp lost(consumer, seq, now) do
    %{
      "consumer" => consumer.name,
      "application" => consumer.application,
      "event" => consumer.event,
      "engineConsumer" => consumer.engine_consumer,
      "streamSequence" => seq,
      "at" => DateTime.to_iso8601(now)
    }
  end

  ## The list

  # The oldest parked messages of each durable consumer, in turn, up to what the status lists in
  # all (#2122): one consumer with many does not hide another's. Those listed stay listed, and only
  # what a consumer's share lacks is read from `EHOS_PARKED`, after the last one listed of it.
  defp listed(pass, connection, now) do
    case JetStream.stream_info(connection, @parked, @parked_subjects) do
      {:ok, nil} ->
        %{pass | messages: [], count: 0, counts: []}

      {:ok, %{"state" => state}} ->
        held = held(pass.messages, state)
        counts = state |> Map.get("subjects", %{}) |> per_consumer()
        pass = %{pass | count: state["messages"] || 0, counts: counted(counts), messages: held}

        counts
        |> shares(@listed, div(DateTime.to_unix(now), @turn_seconds))
        |> Enum.reduce_while(%{pass | messages: []}, &share_listed(&1, &2, connection, held))
        |> then(&%{&1 | messages: Enum.sort_by(&1.messages, fn entry -> entry["sequence"] end)})

      {:error, message} ->
        failed(pass, message)
    end
  end

  # A NATS that does not answer, or a pass out of time, leaves the list the last pass made, of
  # messages still held.
  defp share_listed({consumer, share}, pass, connection, held) do
    if late?(pass),
      do: {:halt, %{late(pass) | messages: held}},
      else:
        consumer_shared(
          consumer_listed(connection, {consumer, share}, held, pass.deadline),
          pass,
          held
        )
  end

  defp consumer_shared(listed, pass, held) do
    case listed do
      :late -> {:halt, %{late(pass) | messages: held}}
      {:ok, entries} -> {:cont, %{pass | messages: pass.messages ++ entries}}
      {:error, message} -> {:halt, %{failed(pass, message) | messages: held}}
    end
  end

  # #2289: how many copies each application's consumers have, as its name in theirs says, so that
  # a person sees the count of the applications they may see, though a consumer is gone.
  defp counted(counts) do
    counts
    |> Enum.group_by(
      fn {consumer, _count} -> Streams.consumer_application(consumer) end,
      fn {_consumer, count} -> count end
    )
    # A name no application of EHOS has would be refused by the status's schema.
    |> Enum.filter(fn {application, _counts} ->
      application not in [nil, ""] and byte_size(application) <= 63
    end)
    |> Enum.map(fn {application, counts} -> {application, Enum.sum(counts)} end)
    |> Enum.sort()
    |> Enum.take(@applications)
    |> Enum.map(fn {application, count} -> %{"application" => application, "count" => count} end)
  end

  # How many copies each durable consumer has, from the count of each subject of `EHOS_PARKED`.
  defp per_consumer(subjects) do
    Enum.reduce(subjects, %{}, fn {subject, count}, counts ->
      Map.update(counts, subject |> String.split(".") |> List.last(), count, &(&1 + count))
    end)
  end

  # Up to `room` in all, one to each consumer in turn while it has more: the share of each. #2167:
  # with more consumers than `room`, the turn starts at the consumer `turn` names, one later each
  # time, so that the consumers past the first `room` get their rows too; each time, one consumer
  # leaves the list and one comes in, which one read lists.
  defp shares(counts, room, turn) do
    sorted = Enum.sort(counts)
    start = if length(sorted) > room, do: rem(turn, length(sorted)), else: 0
    {before, from} = Enum.split(sorted, start)

    (from ++ before)
    |> Enum.map(fn {consumer, count} -> {consumer, 0, count} end)
    |> dealt(room)
    |> Enum.map(fn {consumer, share, _count} -> {consumer, share} end)
  end

  defp dealt(shares, room) do
    if room > 0 and Enum.any?(shares, fn {_consumer, share, count} -> share < count end) do
      {shares, room} =
        Enum.map_reduce(shares, room, fn
          {consumer, share, count}, room when room > 0 and share < count ->
            {{consumer, share + 1, count}, room - 1}

          held, room ->
            {held, room}
        end)

      dealt(shares, room)
    else
      shares
    end
  end

  # The oldest `share` copies of `consumer`: those listed, then the next after them.
  defp consumer_listed(connection, {consumer, share}, held, deadline) do
    kept = held |> Enum.filter(&(&1["consumer"] == consumer)) |> Enum.take(share)
    from = Enum.reduce(kept, 0, &max(&1["sequence"], &2)) + 1
    wanted = {from, share - length(kept), deadline}
    refilled(connection, "$EHOS.PARKED.*.#{consumer}", wanted, kept)
  end

  defp refilled(_connection, _subject, {_from, wanted, _deadline}, entries) when wanted <= 0,
    do: {:ok, entries}

  defp refilled(connection, subject, {_from, _wanted, deadline} = wanted, entries) do
    if past?(deadline), do: :late, else: refill_read(connection, subject, wanted, entries)
  end

  defp refill_read(connection, subject, {from, wanted, deadline}, entries) do
    case JetStream.message(connection, @parked, %{"seq" => from, "next_by_subj" => subject}) do
      {:ok, nil} ->
        {:ok, entries}

      {:ok, %{"seq" => seq, "subject" => subject_held, "headers" => headers}} ->
        headers = Map.new(headers)
        entry = entry(seq, consumer_of(subject_held, headers), headers)
        refilled(connection, subject, {seq + 1, wanted - 1, deadline}, entries ++ [entry])

      {:error, message} ->
        {:error, message}
    end
  end

  # A stream made again, as after a lost volume, holds none of what was listed.
  defp held(messages, %{"first_seq" => first, "last_seq" => last}),
    do:
      messages
      |> Enum.filter(&(&1["sequence"] in first..last//1))
      |> Enum.sort_by(& &1["sequence"])

  defp held(_messages, _state), do: []

  # A copy's consumer, from its subject and the headers it was parked with.
  defp consumer_of(subject, headers) do
    ["$EHOS", "PARKED", stream, name] = String.split(subject, ".")

    %{
      name: name,
      stream: stream,
      application: headers["Ehos-Parked-Application"] || stream,
      event: headers["Ehos-Parked-Event"] || "",
      engine_consumer: headers["Ehos-Parked-Engine-Consumer"] || ""
    }
  end

  defp at(nil), do: nil

  defp at(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      {:error, _reason} -> nil
    end
  end

  defp time(nil), do: nil

  defp time(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> time |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      {:error, _reason} -> nil
    end
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end

defmodule Ehos.Operator.Nats.Delivery do
  @moduledoc """
  How each durable consumer of an environment takes its messages (D-206), as the environment's
  status records it: from what NATS said of the consumer and of its stream on the operator's pass,
  and from what the status recorded on the pass before.

  A record says how many messages wait to be delivered, how many were delivered and wait for an
  acknowledgement, and how many of those were delivered again. It says since when nothing moved
  the consumer's acknowledgement floor while messages waited (`since`): the oldest message it has
  not acknowledged was in its stream at that time, so it is at least that old. Each record names
  its problems:

    * `stuck` — nothing moved the floor for 5 minutes while messages waited: the oldest message
      waits for an acknowledgement, whatever later messages were acknowledged;
    * `blocked` — the consumer has as many messages unacknowledged as it hands out, and delivers
      nothing more until one is acknowledged;
    * `atRisk` — its stream will soon drop a message the consumer has not acknowledged: the oldest
      has waited for 80 % of the stream's maximum age, or every message of its event that the
      stream holds waits and the stream holds 80 % of its maximum size;
    * `missed` — its stream dropped a message the consumer had not acknowledged, at `missedAt`, when
      it was first found, kept for the stream's maximum age.

  What `missed` finds: a message that waited longer than the stream's maximum age; while messages
  were delivered and not acknowledged on the pass before, a stream that no longer holds the
  message after the floor of that pass; and messages that waited on the pass before when none
  waits now and nothing was acknowledged. It does not find a message never delivered that the
  stream dropped while others still wait, or that the subscriber took before the next pass;
  `atRisk` can say so before, but not of a stream that
  fills between two passes. The second can count as missed what was not: a message the subscriber
  acknowledged in the last seconds before the stream dropped it, and, as NATS sets a floor when it
  makes the consumer and when nothing waits, a message of another event of the stream between the
  floor and the consumer's own.

  Pure: `Ehos.Operator.Nats.Streams` reads NATS, and the environment's controller writes the status.
  """

  @typedoc """
  What a pass read of one consumer: its NATS name, its application, event and engine consumer, its
  stream, NATS's `$JS.API.CONSUMER.INFO` answer and its stream's `config` and `state`.
  """
  @type facts :: %{
          name: String.t(),
          application: String.t(),
          event: String.t(),
          engine_consumer: String.t(),
          stream: String.t(),
          consumer: map(),
          stream_info: map()
        }

  @typedoc "A consumer's entry in the environment's status, as `field/0` holds it."
  @type entry :: %{String.t() => term()}

  # How long the floor may stay put while messages wait before the consumer is `stuck`.
  @stuck_seconds 5 * 60
  # The share of a stream's limit at which a consumer's backlog is at risk.
  @risk 0.8
  @nanoseconds 1_000_000_000

  @problems ["missed", "blocked", "atRisk", "stuck"]

  @doc """
  The most consumers an environment's status records. Each needs its record on the next pass, to
  know since when its messages wait, so no account may have more.
  """
  @spec recorded() :: pos_integer()
  # #2113: a record whose names have their longest lengths is about 1.1 KB, and the object's
  # managed fields name each record by its consumer again. With the rest of the status at its
  # most, the parked messages' lists among it, and the 8 streams of the chart's default, 256 of
  # them keep the object at about 1.3 MB of the 1.5 MiB etcd keeps of an object; 512 would not
  # fit. An account of several hundred streams does not fit either: #2294.
  def recorded, do: 256

  @doc "The status field that records each durable consumer's delivery."
  @spec field() :: String.t()
  def field, do: "eventsDelivery"

  @doc "The problems a record may name, the gravest first."
  @spec problems() :: [String.t()]
  def problems, do: @problems

  @doc """
  The records of `facts`, the consumers read on the pass at `now`, from `previous`, the records the
  status held, in the order of the consumers' names.
  """
  @spec records([facts()], [entry()], DateTime.t()) :: [entry()]
  def records(facts, previous, now) do
    before = Map.new(previous, &{&1["consumer"], &1})

    facts
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&record(&1, Map.get(before, &1.name), DateTime.truncate(now, :second)))
  end

  @doc """
  The problems each record of `records` names that `previous` did not name for that consumer, as
  `{record, problem}`, the gravest first.
  """
  @spec new_problems([entry()], [entry()]) :: [{entry(), String.t()}]
  def new_problems(records, previous) do
    before = Map.new(previous, &{&1["consumer"], &1["problems"] || []})

    for record <- records,
        problem <- record["problems"],
        problem not in Map.get(before, record["consumer"], []),
        do: {record, problem}
  end

  defp record(facts, previous, now) do
    info = facts.consumer
    waiting = count(info["num_pending"])
    unacknowledged = count(info["num_ack_pending"])
    ack_floor = count(get_in(info, ["ack_floor", "consumer_seq"]))
    floor = count(get_in(info, ["ack_floor", "stream_seq"]))
    limits = limits(facts)

    since = since(waiting + unacknowledged, ack_floor, previous, now)
    now_held = %{since: since, floor: floor, ack_floor: ack_floor, held: waiting + unacknowledged}
    missed_at = missed_at(missed?(now_held, previous, limits, now), previous, limits, now)

    problems =
      Enum.filter(@problems, fn
        "missed" ->
          not is_nil(missed_at)

        "blocked" ->
          blocked?(unacknowledged, get_in(info, ["config", "max_ack_pending"]))

        "atRisk" ->
          at_risk?(since, waiting + unacknowledged, limits, now)

        "stuck" ->
          waited(since, now) >= @stuck_seconds
      end)

    %{
      "consumer" => facts.name,
      "application" => facts.application,
      "event" => facts.event,
      "engineConsumer" => facts.engine_consumer,
      "waiting" => waiting,
      "unacknowledged" => unacknowledged,
      "redelivered" => count(info["num_redelivered"]),
      "ackFloor" => ack_floor,
      "floor" => floor,
      "problems" => problems
    }
    |> maybe_put("since", since && DateTime.to_iso8601(since))
    |> maybe_put("missedAt", missed_at && DateTime.to_iso8601(missed_at))
  end

  # NATS's counts; anything else as none.
  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_none), do: 0

  # A consumer that hands out no more than a limit has reached it; one with none is never blocked.
  defp blocked?(unacknowledged, limit) when is_integer(limit) and limit > 0,
    do: unacknowledged >= limit

  defp blocked?(_unacknowledged, _limit), do: false

  # What the stream holds and keeps: its first sequence, how many messages of the consumer's event
  # it holds, its size, and its limits, in seconds and bytes, nil where it has none.
  defp limits(%{stream_info: %{"config" => config, "state" => state}, event: event}) do
    %{
      first: count(state["first_seq"]),
      of_event: count(get_in(state, ["subjects", event])),
      bytes: count(state["bytes"]),
      max_age: positive(config["max_age"], &div(&1, @nanoseconds)),
      max_bytes: positive(config["max_bytes"], & &1)
    }
  end

  defp positive(value, fun) when is_integer(value) and value > 0, do: fun.(value)
  defp positive(_none, _fun), do: nil

  # Nothing waits: no time to keep. The floor where it was on the pass before: that pass's time.
  defp since(0, _ack_floor, _previous, _now), do: nil

  defp since(_waiting, ack_floor, %{"ackFloor" => ack_floor, "since" => since}, now)
       when is_binary(since) do
    case DateTime.from_iso8601(since) do
      {:ok, at, _offset} -> at
      {:error, _reason} -> now
    end
  end

  defp since(_waiting, _ack_floor, _previous, now), do: now

  defp waited(nil, _now), do: 0
  defp waited(since, now), do: DateTime.diff(now, since)

  # A message waited past the stream's maximum age; the stream no longer holds the message after
  # the floor of the pass before, which was delivered and not acknowledged then; or messages waited
  # on the pass before and none does now, with nothing acknowledged: the stream dropped them.
  defp missed?(held, previous, limits, now) do
    past_age = is_integer(limits.max_age) and waited(held.since, now) > limits.max_age

    dropped =
      match?(%{"unacknowledged" => n} when n > 0, previous) and
        limits.first > count(previous["floor"]) + 1

    vanished =
      held.held == 0 and match?(%{"ackFloor" => floor} when floor == held.ack_floor, previous) and
        count(previous["waiting"]) + count(previous["unacknowledged"]) > 0

    past_age or dropped or vanished
  end

  # When a miss was first found: kept for the stream's maximum age, also while it is found again.
  defp missed_at(missed?, previous, limits, now) do
    case {kept_missed_at(previous, limits, now), missed?} do
      {nil, true} -> now
      {kept, _missed?} -> kept
    end
  end

  defp kept_missed_at(%{"missedAt" => at}, %{max_age: max_age}, now) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, missed, _offset} ->
        if is_nil(max_age) or DateTime.diff(now, missed) < max_age, do: missed

      {:error, _reason} ->
        nil
    end
  end

  defp kept_missed_at(_previous, _limits, _now), do: nil

  defp at_risk?(since, unhandled, limits, now) do
    by_age = is_integer(limits.max_age) and waited(since, now) >= @risk * limits.max_age

    by_size =
      unhandled > 0 and unhandled >= limits.of_event and is_integer(limits.max_bytes) and
        limits.bytes >= @risk * limits.max_bytes

    by_age or by_size
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end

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

    * `stuck` — nothing moved the floor for 5 minutes while messages waited;
    * `blocked` — the consumer has as many messages unacknowledged as it hands out, and delivers
      nothing more until one is acknowledged;
    * `atRisk` — its stream will soon drop a message the consumer has not acknowledged: the oldest
      has waited for 80 % of the stream's maximum age, or every message of its event that the
      stream holds waits and the stream holds 80 % of its maximum size;
    * `missed` — its stream dropped a message the consumer had not acknowledged, at `missedAt`,
      kept for the stream's maximum age.

  What `missed` finds: a message that waited longer than the stream's maximum age, and a message
  delivered and not acknowledged on the pass before that the stream no longer holds. It does not
  find a message never delivered that the stream dropped for its size; `atRisk` says so before.
  A message the subscriber acknowledged in the last seconds before the stream dropped it can be
  counted as missed.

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
  # The most a consumer hands out unacknowledged, when NATS does not say (`Streams`'s).
  @max_ack_pending 1_000

  @problems ["missed", "blocked", "atRisk", "stuck"]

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
    waiting = info["num_pending"] || 0
    unacknowledged = info["num_ack_pending"] || 0
    ack_floor = get_in(info, ["ack_floor", "consumer_seq"]) || 0
    floor = get_in(info, ["ack_floor", "stream_seq"]) || 0
    limits = limits(facts)

    since = since(waiting + unacknowledged, ack_floor, previous, now)
    missed_at = missed_at(missed?(since, floor, previous, limits, now), previous, limits, now)

    problems =
      Enum.filter(@problems, fn
        "missed" ->
          not is_nil(missed_at)

        "blocked" ->
          unacknowledged >= (get_in(info, ["config", "max_ack_pending"]) || @max_ack_pending)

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
      "redelivered" => info["num_redelivered"] || 0,
      "ackFloor" => ack_floor,
      "floor" => floor,
      "problems" => problems
    }
    |> maybe_put("since", since && DateTime.to_iso8601(since))
    |> maybe_put("missedAt", missed_at && DateTime.to_iso8601(missed_at))
  end

  # What the stream holds and keeps: its first sequence, how many messages of the consumer's event
  # it holds, its size, and its limits, in seconds and bytes, nil where it has none.
  defp limits(%{stream_info: %{"config" => config, "state" => state}, event: event}) do
    %{
      first: state["first_seq"] || 0,
      of_event: get_in(state, ["subjects", event]) || 0,
      bytes: state["bytes"] || 0,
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

  # A message waited past the stream's maximum age, or the stream no longer holds the message
  # after the floor of the pass before, which was delivered and not acknowledged then.
  defp missed?(since, _floor, previous, limits, now) do
    past_age = is_integer(limits.max_age) and waited(since, now) > limits.max_age

    dropped =
      match?(%{"unacknowledged" => n} when n > 0, previous) and
        limits.first > previous["floor"] + 1

    past_age or dropped
  end

  defp missed_at(true, _previous, _limits, now), do: now

  defp missed_at(false, %{"missedAt" => at}, %{max_age: max_age}, now) when is_binary(at) do
    with {:ok, missed, _offset} <- DateTime.from_iso8601(at),
         true <- is_nil(max_age) or DateTime.diff(now, missed) < max_age do
      missed
    else
      _ -> nil
    end
  end

  defp missed_at(false, _previous, _limits, _now), do: nil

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

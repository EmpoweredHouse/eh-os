defmodule Ehos.Operator.Nats.Streams do
  @moduledoc """
  An environment's streams and durable consumers, made from what is in force there (D-206): one
  stream for each application whose deployment publishes, and one durable pull consumer for each
  subscribing application, versioned name and engine consumer its deployment is granted. What is
  in force is what the environment's `EhosDeployment` objects carry; the governance plane is never
  asked.

  A pass lists what the account holds, as a user of it, and makes it what is in force: it deletes
  the streams no application publishes on and the consumers no grant names, so that the account's
  limits have room, then makes the streams and consumers that are missing, and changes a stream
  whose limits are not the chart's. A request NATS refuses is said in the result, and the pass goes
  on with the rest; the next pass tries it again. A consumer that is there is kept as it is.

  A consumer takes every message of a stream that the operator had not recorded, or made in the
  pass, since nothing there is older than the grants that wait for it. On a stream already there, it
  takes the messages of the last 5 minutes and every later one: a grant comes in
  force when its deployment is written, and its consumer is made at the environment's next pass, so
  what was published in between still reaches it, and the inbox drops what it took before.

  The environment's status records the streams the account holds after each pass. A recorded
  stream the server no longer holds was lost with its store: it is made again, and the pass says
  whose, so that a person resets those publishers' relays (`lost` in the result).
  """

  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{JetStream, Keys, Settings}

  # The most messages a consumer hands out before one is acknowledged: the bus proxy fetches far
  # fewer at a time, and a stuck inbox then holds no more than this.
  @max_ack_pending 1_000
  # How long a message handed out waits for its acknowledgement before it is handed out again.
  @ack_wait_seconds 30
  @nanoseconds 1_000_000_000
  # NATS keeps a consumer in a directory of its name: the longest a file's name may be.
  @max_name 255
  @hashed "_h"
  # How far back a new consumer on a stream already there starts: more than a pass of the
  # environment, every 30 seconds, and the pass itself take.
  @lookback_seconds 5 * 60

  @typedoc """
  What a pass found and did: the streams in force, those the account holds, how many consumers are
  in place, how many wait for a publisher with no stream there, the recorded streams the server
  lost, and what NATS refused.
  """
  @type result :: %{
          published: [String.t()],
          streams: [String.t()],
          consumers: non_neg_integer(),
          waiting: non_neg_integer(),
          lost: [String.t()],
          refused: [String.t()]
        }

  @doc """
  Makes the streams and consumers of `environment`, an `EhosEnvironment` as the API server returned
  it, what `deployments`, its `EhosDeployment` objects, carry: `{:ok, result}` once the account was
  read, also when NATS refused some of the pass's requests, which `result.refused` says;
  `{:error, message}` when it could not be read, to try again. `now` is when the pass runs.

  An environment that has no stream recorded and nothing in force is not asked about.
  """
  @spec ensure(K8s.Conn.t(), map(), [map()], Settings.t(), DateTime.t()) ::
          {:ok, result()} | {:error, String.t()}
  def ensure(conn, environment, deployments, %Settings{} = settings, now) do
    wanted = wanted(deployments)
    recorded = recorded(environment)

    if recorded == [] and wanted.streams == [] do
      {:ok,
       %{
         published: [],
         streams: [],
         consumers: 0,
         waiting: length(wanted.consumers),
         lost: [],
         refused: []
       }}
    else
      made(conn, environment, {wanted, recorded}, settings, now)
    end
  end

  @doc "The status field that records the streams the operator made in an environment."
  @spec recorded_field() :: String.t()
  def recorded_field, do: "eventsStreams"

  @doc """
  The NATS name of the durable consumer through which `engine_consumer` of `application` takes
  `event`: the three parts, each with `_` written `__`, `.` written `_d` and `:` written `_c`,
  joined by `_s`, so that two triples never share a name, and none holds a character NATS refuses
  in one. A name longer than NATS keeps is `_h`, the SHA-256 of the three parts in hex, `_`, and
  the start of the long name: no short name starts with `_`.

      iex> Ehos.Operator.Nats.Streams.consumer_name("office", "billing.invoice_issued.v1", "office.ledger:inbox:invoices")
      "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices"
  """
  @spec consumer_name(String.t(), String.t(), String.t()) :: String.t()
  def consumer_name(application, event, engine_consumer) do
    name = Enum.map_join([application, event, engine_consumer], "_s", &escaped/1)

    if byte_size(name) <= @max_name do
      name
    else
      hash =
        :crypto.hash(:sha256, Enum.join([application, event, engine_consumer], "\n"))
        |> Base.encode16(case: :lower)

      binary_part(@hashed <> hash <> "_" <> name, 0, @max_name)
    end
  end

  @doc """
  The stream an event is published on: its publisher's, whose name is the event's first part.
  """
  @spec stream_of(String.t()) :: String.t()
  def stream_of(event), do: event |> String.split(".", parts: 2) |> hd()

  defp escaped(part) do
    part
    |> String.replace("_", "__")
    |> String.replace(".", "_d")
    |> String.replace(":", "_c")
  end

  # What is in force: the streams of the applications that publish, and a consumer for each
  # subscribing application, name and engine consumer, on its publisher's stream.
  defp wanted(deployments) do
    in_force = Enum.reject(deployments, &is_map_key(&1["metadata"], "deletionTimestamp"))

    streams =
      for %{"spec" => %{"application" => application, "publishes" => [_ | _]}} <- in_force,
          uniq: true,
          do: application

    consumers =
      for %{"spec" => %{"application" => application} = spec} <- in_force,
          %{"name" => event, "consumers" => engine_consumers} <- spec["subscribes"] || [],
          engine_consumer <- engine_consumers,
          uniq: true do
        %{
          stream: stream_of(event),
          name: consumer_name(application, event, engine_consumer),
          event: event
        }
      end

    %{streams: Enum.sort(streams), consumers: Enum.sort_by(consumers, & &1.name)}
  end

  defp recorded(environment) do
    case get_in(environment, ["status", recorded_field()]) do
      streams when is_list(streams) -> streams
      _none -> []
    end
  end

  defp made(conn, %{"metadata" => metadata}, {wanted, recorded}, settings, now) do
    with {:ok, keys} <- Keys.read(conn, metadata["namespace"]),
         {:ok, ca} <- Nats.ca(conn, metadata["namespace"]) do
      account = Keys.account(keys, metadata["uid"])

      JetStream.as_account(settings, ca, account, now, "ehos-streams", fn connection ->
        reconciled(connection, wanted, recorded, {settings, now})
      end)
    end
  end

  defp reconciled(connection, wanted, recorded, {settings, now}) do
    with {:ok, held} <- JetStream.stream_names(connection) do
      {deleted, refused} =
        attempt(held -- wanted.streams, &JetStream.delete_stream(connection, &1))

      kept = held -- deleted

      {consumers, pruning} =
        pruned(connection, Enum.filter(wanted.streams, &(&1 in kept)), wanted)

      {made, putting} = attempt(wanted.streams, &stream_put(connection, &1, &1 in kept, settings))
      present = Enum.filter(wanted.streams, &(&1 in kept or &1 in made))
      fresh = made ++ (present -- recorded)
      waiting = Enum.reject(wanted.consumers, &(&1.stream in present))

      {_created, making} =
        wanted.consumers
        |> Enum.filter(
          &(&1.stream in present and &1.name not in Map.get(consumers, &1.stream, []))
        )
        |> attempt(&consumer_made(connection, &1, &1.stream in fresh, now))

      {:ok,
       %{
         published: wanted.streams,
         streams: Enum.sort(Enum.uniq(kept ++ made)),
         consumers: length(wanted.consumers) - length(waiting) - length(making),
         waiting: length(waiting),
         lost: Enum.filter(recorded, &(&1 in wanted.streams and &1 not in held)),
         refused: refused ++ pruning ++ putting ++ making
       }}
    end
  end

  # The consumers each stream holds once those no grant names are deleted, before any is made, so
  # an account at its limit has room for a grant that moved.
  defp pruned(connection, streams, wanted) do
    Enum.reduce(streams, {%{}, []}, fn stream, {consumers, refused} ->
      names = for %{stream: ^stream, name: name} <- wanted.consumers, do: name

      case JetStream.consumer_names(connection, stream) do
        {:ok, held} ->
          {deleted, failed} =
            attempt(held -- names, &JetStream.delete_consumer(connection, stream, &1))

          {Map.put(consumers, stream, held -- deleted), refused ++ failed}

        {:error, message} ->
          {Map.put(consumers, stream, names), refused ++ [message]}
      end
    end)
  end

  # Each item `fun` took (`:ok`, or `:made` for those it made, which alone are kept for a stream),
  # and the message of each it did not.
  defp attempt(items, fun) do
    Enum.reduce(items, {[], []}, fn item, {done, refused} ->
      case fun.(item) do
        :ok -> {done ++ [item], refused}
        :made -> {done ++ [item], refused}
        :kept -> {done, refused}
        {:error, message} -> {done, refused ++ [message]}
      end
    end)
  end

  defp stream_put(connection, name, false, settings) do
    with :ok <- JetStream.put_stream(connection, stream_config(name, settings), :create),
         do: :made
  end

  # A stream the server holds is changed only when its limits are not the chart's.
  defp stream_put(connection, name, true, settings) do
    config = stream_config(name, settings)

    case JetStream.stream(connection, name) do
      {:ok, nil} -> stream_put(connection, name, false, settings)
      {:ok, held} -> changed(connection, held, config)
      {:error, message} -> {:error, message}
    end
  end

  defp changed(connection, held, config) do
    if Map.take(held, ["max_age", "max_bytes"]) == Map.take(config, ["max_age", "max_bytes"]),
      do: :kept,
      else: with(:ok <- JetStream.put_stream(connection, config, :update), do: :kept)
  end

  # D-206: limits retention, the oldest discarded first, on the volume. One replica: an account's
  # storage counts each replica, and the operator's sum of the accounts holds one.
  defp stream_config(name, settings) do
    %{
      "name" => name,
      "subjects" => ["#{name}.>"],
      "retention" => "limits",
      "storage" => "file",
      "discard" => "old",
      "max_age" => settings.stream_max_age * @nanoseconds,
      "max_bytes" => settings.stream_max_bytes,
      "num_replicas" => 1
    }
  end

  defp consumer_made(connection, consumer, fresh?, now) do
    JetStream.create_consumer(connection, consumer.stream, consumer_config(consumer, fresh?, now))
  end

  defp consumer_config(consumer, fresh?, now) do
    %{
      "durable_name" => consumer.name,
      "filter_subject" => consumer.event,
      "ack_policy" => "explicit",
      "ack_wait" => @ack_wait_seconds * @nanoseconds,
      "max_ack_pending" => @max_ack_pending,
      "max_deliver" => -1,
      "replay_policy" => "instant"
    }
    |> Map.merge(delivery(fresh?, now))
  end

  defp delivery(true, _now), do: %{"deliver_policy" => "all"}

  defp delivery(false, now) do
    start = now |> DateTime.add(-@lookback_seconds) |> DateTime.to_iso8601()
    %{"deliver_policy" => "by_start_time", "opt_start_time" => start}
  end
end

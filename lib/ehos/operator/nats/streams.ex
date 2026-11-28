defmodule Ehos.Operator.Nats.Streams do
  @moduledoc """
  An environment's streams and durable consumers, made from what is in force there (D-206): one
  stream for each application whose deployment publishes, and one durable pull consumer for each
  subscribing application, versioned name and engine consumer its deployment is granted. What is
  in force is what the environment's `EhosDeployment` objects carry; the governance plane is never
  asked.

  A pass lists what the account holds, as a user of it, and makes it what is in force: it deletes
  the consumers no grant names and the streams no application publishes on, then makes the
  streams and consumers that are missing, and changes a stream whose limits are not the chart's.
  It stops at the first request NATS refuses, and the next pass goes on from there.

  The environment's status records the streams the operator made. A recorded stream the server no
  longer holds was lost with its store: it is made again, and the pass says whose, so that a
  person resets those publishers' relays (`lost` in the result).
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

  @typedoc "What a pass made or found."
  @type result :: %{
          streams: [String.t()],
          consumers: non_neg_integer(),
          waiting: non_neg_integer(),
          lost: [String.t()]
        }

  @doc """
  Makes the streams and consumers of `environment`, an `EhosEnvironment` as the API server returned
  it, what `deployments`, its `EhosDeployment` objects, carry: `{:ok, result}` with the streams
  that are now there, how many consumers are, how many wait for a publisher that has no stream
  there, and which recorded streams were lost; `{:error, message}` to try again. `now` is when the
  pass's user of the account is issued.

  An environment that has no stream recorded and nothing in force is not asked about.
  """
  @spec ensure(K8s.Conn.t(), map(), [map()], Settings.t(), DateTime.t()) ::
          {:ok, result()} | {:error, String.t()}
  def ensure(conn, environment, deployments, %Settings{} = settings, now) do
    wanted = wanted(deployments)
    recorded = recorded(environment)

    if recorded == [] and wanted.streams == [] do
      {:ok, %{streams: [], consumers: 0, waiting: length(wanted.consumers), lost: []}}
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
        reconciled(connection, wanted, recorded, settings)
      end)
    end
  end

  defp reconciled(connection, wanted, recorded, settings) do
    with {:ok, held} <- JetStream.stream_names(connection),
         :ok <- each(held -- wanted.streams, &JetStream.delete_stream(connection, &1)),
         {:ok, made} <- streams_made(connection, wanted.streams, held, settings),
         {:ok, consumers} <- consumers_made(connection, wanted.consumers, wanted.streams, made) do
      {:ok,
       %{
         streams: wanted.streams,
         consumers: consumers,
         waiting: length(wanted.consumers) - consumers,
         lost: Enum.sort(Enum.filter(made, &(&1 in recorded)))
       }}
    end
  end

  # The streams that were missing, made now.
  defp streams_made(connection, streams, held, settings) do
    Enum.reduce_while(streams, {:ok, []}, fn name, {:ok, made} ->
      case stream_put(connection, name, name in held, settings) do
        :made -> {:cont, {:ok, [name | made]}}
        :ok -> {:cont, {:ok, made}}
        error -> {:halt, error}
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
      do: :ok,
      else: JetStream.put_stream(connection, config, :update)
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

  # Consumers of a publisher with no stream there wait for it. On a stream made in this pass, a
  # consumer takes everything in it: nothing there is older than the pass.
  defp consumers_made(connection, consumers, streams, made) do
    by_stream =
      consumers
      |> Enum.filter(&(&1.stream in streams))
      |> Enum.group_by(& &1.stream)

    Enum.reduce_while(streams, {:ok, 0}, fn stream, {:ok, count} ->
      wanted = Map.get(by_stream, stream, [])

      case consumers_of(connection, stream, wanted, stream in made) do
        :ok -> {:cont, {:ok, count + length(wanted)}}
        error -> {:halt, error}
      end
    end)
  end

  defp consumers_of(connection, stream, wanted, new_stream?) do
    names = Enum.map(wanted, & &1.name)

    with {:ok, held} <- JetStream.consumer_names(connection, stream),
         :ok <- each(held -- names, &JetStream.delete_consumer(connection, stream, &1)) do
      wanted
      |> Enum.reject(&(&1.name in held))
      |> each(&JetStream.create_consumer(connection, stream, consumer_config(&1, new_stream?)))
    end
  end

  defp consumer_config(consumer, new_stream?) do
    %{
      "durable_name" => consumer.name,
      "filter_subject" => consumer.event,
      "deliver_policy" => if(new_stream?, do: "all", else: "new"),
      "ack_policy" => "explicit",
      "ack_wait" => @ack_wait_seconds * @nanoseconds,
      "max_ack_pending" => @max_ack_pending,
      "max_deliver" => -1,
      "replay_policy" => "instant"
    }
  end

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end
end

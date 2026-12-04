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
  read them (`unseen`), and messages gone from their stream before they were copied (`lost`). When
  `EHOS_PARKED` is full, the operator stops at that advisory (`full`) and copies nothing more until
  a person delivers again or drops what is parked.

  A person's request is on the environment's object (`requests_field/0`), written by the governance
  plane: to deliver again, or to drop, one parked message or every one of a consumer. To deliver
  again, the operator publishes the copy, with its own id, on `<name>.again.<consumer>` in its
  publisher's stream, which only that durable consumer takes, and deletes the copy. The status
  names each request done (`handled`), so the governance plane leaves it out the next time it
  writes them.
  """

  alias Ehos.Operator.Nats.JetStream

  @parking "EHOS_PARKING"
  @parked "EHOS_PARKED"
  @parked_subjects "$EHOS.PARKED.>"
  # An advisory is about 300 bytes: 10,000 of them fit 4 MiB.
  @parking_messages 10_000
  @parking_bytes 4 * 1024 * 1024
  # What the status lists of what is parked, lost and handled, as its schema holds it.
  @listed 100
  # How many advisories, and how many messages of a request, a pass takes: the rest wait for the
  # next one, 30 seconds later.
  @per_pass 100

  @typedoc "A durable consumer as `Ehos.Operator.Nats.Streams` makes it."
  @type consumer :: %{
          name: String.t(),
          stream: String.t(),
          event: String.t(),
          application: String.t(),
          engine_consumer: String.t()
        }

  @typedoc """
  What a pass leaves: the status to write, the messages it parked in this pass, and what NATS
  refused or did not answer.
  """
  @type result :: %{status: map(), parked: [map()], refused: [String.t()]}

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
        "num_replicas" => 1
      }
    ]
  end

  @doc """
  Runs one pass over `connection`, an account's, for `environment`, the `EhosEnvironment` as the
  API server returned it, whose durable consumers in force are `consumers`, at `now`: first the
  requests, then the advisories, then the list. It stops at the first request NATS does not answer,
  and the status keeps what the pass did until then.
  """
  @spec pass(pid(), map(), [consumer()], DateTime.t()) :: result()
  def pass(connection, environment, consumers, now) do
    previous = get_in(environment, ["status", field()]) || %{}
    requests = get_in(environment, ["spec", requests_field()]) || []
    by_name = Map.new(consumers, &{&1.name, &1})

    %{
      read_to: previous["readTo"] || 0,
      unseen: previous["unseen"] || 0,
      full: false,
      messages: previous["messages"] || [],
      lost: previous["lost"] || [],
      handled: previous["handled"] || [],
      parked: [],
      refused: [],
      halted: false
    }
    |> step(&requests_done(&1, connection, requests, by_name))
    |> step(&advisories_read(&1, connection, by_name, DateTime.truncate(now, :second)))
    |> step(&listed(&1, connection))
    |> result()
  end

  defp step(%{halted: true} = pass, _fun), do: pass
  defp step(pass, fun), do: fun.(pass)

  defp result(pass) do
    status =
      %{
        "readTo" => pass.read_to,
        "unseen" => pass.unseen,
        "full" => pass.full,
        "count" => Map.get(pass, :count, length(pass.messages)),
        "messages" => Enum.take(pass.messages, @listed),
        "lost" => Enum.take(pass.lost, -@listed),
        "handled" => Enum.take(pass.handled, -@listed)
      }

    %{status: status, parked: Enum.reverse(pass.parked), refused: Enum.reverse(pass.refused)}
  end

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
      pass = request_done(pass, connection, request, by_name)
      if pass.halted, do: {:halt, pass}, else: {:cont, pass}
    end)
  end

  defp request_done(pass, connection, request, by_name) do
    case targets(connection, request) do
      {:ok, sequences, complete?} ->
        pass = targets_done(pass, connection, {request["action"], sequences}, by_name)

        if complete? and not pass.halted,
          do: %{pass | handled: pass.handled ++ [request["id"]]},
          else: pass

      {:error, message} ->
        failed(pass, message)
    end
  end

  defp targets_done(pass, connection, {action, sequences}, by_name) do
    Enum.reduce_while(sequences, pass, fn sequence, pass ->
      case target_done(connection, action, sequence, by_name) do
        :ok -> {:cont, unlisted(pass, sequence)}
        {:error, message} -> {:halt, failed(pass, message)}
      end
    end)
  end

  # One message, or up to a pass's worth of a consumer's, and whether that is all of them.
  # A person may act on the consumers of the applications they deploy alone, and the governance
  # plane checked the consumer named: a sequence that is another consumer's is not taken.
  defp targets(connection, %{"sequence" => sequence, "consumer" => consumer})
       when is_integer(sequence) do
    case JetStream.message(connection, @parked, %{"seq" => sequence}) do
      {:ok, %{"subject" => "$EHOS.PARKED." <> rest}} ->
        if rest |> String.split(".") |> List.last() == consumer,
          do: {:ok, [sequence], true},
          else: {:ok, [], true}

      {:ok, _none} ->
        {:ok, [], true}

      {:error, message} ->
        {:error, message}
    end
  end

  defp targets(connection, %{"consumer" => consumer}) when is_binary(consumer) do
    subject = "$EHOS.PARKED.*.#{consumer}"
    sequences(connection, subject, 1, [])
  end

  defp targets(_connection, _request), do: {:ok, [], true}

  defp sequences(_connection, _subject, _from, taken) when length(taken) >= @per_pass,
    do: {:ok, Enum.reverse(taken), false}

  defp sequences(connection, subject, from, taken) do
    case JetStream.message(connection, @parked, %{"seq" => from, "next_by_subj" => subject}) do
      {:ok, nil} -> {:ok, Enum.reverse(taken), true}
      {:ok, %{"seq" => seq}} -> sequences(connection, subject, seq + 1, [seq | taken])
      {:error, message} -> {:error, message}
    end
  end

  defp target_done(connection, "drop", sequence, _by_name),
    do: JetStream.delete_message(connection, @parked, sequence)

  defp target_done(connection, "deliver", sequence, by_name) do
    case JetStream.message(connection, @parked, %{"seq" => sequence}) do
      {:ok, nil} -> :ok
      {:ok, copy} -> delivered(connection, copy, by_name)
      {:error, message} -> {:error, message}
    end
  end

  defp target_done(_connection, _action, _sequence, _by_name), do: :ok

  # A consumer no grant names any more takes nothing: the copy stays for a person to drop.
  defp delivered(connection, %{"subject" => subject, "headers" => headers} = copy, by_name) do
    consumer = subject |> String.split(".") |> List.last()

    with %{event: event} <- by_name[consumer],
         {:ok, _seq} <-
           JetStream.publish(
             connection,
             again_subject(event, consumer),
             copy["data"],
             again(headers)
           ) do
      JetStream.delete_message(connection, @parked, copy["seq"])
    else
      nil -> :ok
      {:error, message} -> {:error, message}
    end
  end

  # The headers the bus proxy reads, with the message's own id as JetStream's.
  defp again(headers) do
    {own, kept} =
      Enum.split_with(headers, fn {key, _value} -> String.starts_with?(key, "Ehos-Parked-") end)

    id = Enum.find_value(own, fn {key, value} -> key == "Ehos-Parked-Id" && value end)

    kept
    |> Enum.reject(fn {key, _value} -> key == "Nats-Msg-Id" end)
    |> then(&if(id, do: [{"Nats-Msg-Id", id} | &1], else: &1))
  end

  defp unlisted(pass, sequence),
    do: %{pass | messages: Enum.reject(pass.messages, &(&1["sequence"] == sequence))}

  ## Advisories

  defp advisories_read(pass, connection, by_name, now) do
    case JetStream.stream_info(connection, @parking, ">") do
      {:ok, nil} -> pass
      {:ok, %{"state" => state}} -> from_parking(pass, connection, state, {by_name, now})
      {:error, message} -> failed(pass, message)
    end
  end

  defp from_parking(pass, connection, state, context) do
    first = state["first_seq"] || 0
    last = state["last_seq"] || 0

    # A stream made again, as after a lost volume, counts from 1 again.
    pass = if pass.read_to > last, do: %{pass | read_to: 0}, else: pass

    pass =
      if last >= first and first > pass.read_to + 1 and state["messages"] not in [nil, 0],
        do: %{pass | unseen: pass.unseen + first - pass.read_to - 1, read_to: first - 1},
        else: pass

    upto = min(last, pass.read_to + @per_pass)

    Enum.reduce_while((pass.read_to + 1)..upto//1, pass, fn sequence, pass ->
      case advisory_taken(pass, connection, sequence, context) do
        {:ok, pass} -> {:cont, %{pass | read_to: sequence}}
        {:stop, pass} -> {:halt, pass}
      end
    end)
  end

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
    case by_name[name] do
      # A consumer no grant names any more: nothing would take it again.
      nil -> {:ok, pass}
      consumer -> copied(pass, connection, {stream, seq, advisory, consumer}, now)
    end
  end

  defp advised(pass, _connection, _unreadable, _context), do: {:ok, pass}

  defp copied(pass, connection, {stream, seq, advisory, consumer}, now) do
    case JetStream.message(connection, stream, %{"seq" => seq}) do
      {:ok, nil} ->
        {:ok, %{pass | lost: pass.lost ++ [lost(consumer, seq, now)]}}

      {:ok, message} ->
        kept(pass, connection, {message, advisory, consumer}, now)

      {:error, message} ->
        {:stop, failed(pass, message)}
    end
  end

  defp kept(pass, connection, {message, advisory, consumer}, now) do
    headers = parked_headers(message, advisory, consumer, now)
    subject = "$EHOS.PARKED.#{consumer.stream}.#{consumer.name}"

    case JetStream.publish(connection, subject, message["data"], headers) do
      {:ok, sequence} ->
        entry = entry(sequence, consumer, Map.new(headers))

        listed =
          if length(pass.messages) < @listed, do: pass.messages ++ [entry], else: pass.messages

        {:ok, %{pass | messages: listed, parked: [entry | pass.parked]}}

      {:error, refusal} ->
        {:stop, %{failed(pass, refusal) | full: full?(refusal)}}
    end
  end

  # JetStream refuses a message past a stream's limits, or past the account's.
  defp full?(refusal), do: refusal =~ ~r/maximum|limit|insufficient resources/i

  # The message's own headers, its id kept apart from JetStream's, so that copies of one message
  # parked for two consumers are not taken as one; and what is known of its parking.
  defp parked_headers(message, advisory, consumer, now) do
    {ids, rest} = Enum.split_with(message["headers"], fn {key, _} -> key == "Nats-Msg-Id" end)
    id = Enum.find_value(ids, fn {_key, value} -> value end)

    rest ++
      Enum.reject(
        [
          {"Ehos-Parked-Id", id},
          {"Ehos-Parked-Published-At", message["time"]},
          {"Ehos-Parked-At", DateTime.to_iso8601(now)},
          {"Ehos-Parked-Deliveries", to_string(advisory["deliveries"] || 0)},
          {"Ehos-Parked-Reason", advisory["reason"]},
          {"Ehos-Parked-Application", consumer.application},
          {"Ehos-Parked-Event", consumer.event},
          {"Ehos-Parked-Engine-Consumer", consumer.engine_consumer}
        ],
        fn {_key, value} -> value in [nil, ""] end
      )
  end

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

  # The oldest parked messages, up to what the status lists: those listed, then the next ones
  # `EHOS_PARKED` holds after them.
  defp listed(pass, connection) do
    case JetStream.stream_info(connection, @parked, ">") do
      {:ok, nil} ->
        Map.merge(pass, %{messages: [], count: 0})

      {:ok, %{"state" => state}} ->
        refilled(Map.put(pass, :count, state["messages"] || 0), connection)

      {:error, message} ->
        failed(pass, message)
    end
  end

  defp refilled(%{messages: messages, count: count} = pass, connection)
       when length(messages) < @listed and count > length(messages) do
    from = Enum.reduce(messages, 0, &max(&1["sequence"], &2)) + 1

    case JetStream.message(connection, @parked, %{
           "seq" => from,
           "next_by_subj" => @parked_subjects
         }) do
      {:ok, nil} ->
        pass

      {:ok, %{"seq" => seq, "subject" => subject, "headers" => headers}} ->
        headers = Map.new(headers)
        entry = entry(seq, consumer_of(subject, headers), headers)
        refilled(%{pass | messages: messages ++ [entry]}, connection)

      {:error, message} ->
        failed(pass, message)
    end
  end

  defp refilled(pass, _connection), do: pass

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

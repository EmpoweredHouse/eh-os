defmodule Ehos.BusProxy.Consume do
  @moduledoc """
  Hands an application the next messages of its own durable consumers, and passes its
  acknowledgements to NATS (D-206, D-210).

  A fetch names an engine consumer and one name it takes, which together name one durable consumer
  the configuration holds; any other is refused. One fetch at a time is served for each durable
  consumer, so the polls held are bounded by what the operator made. The proxy first takes what the
  consumer holds now, up to the number asked; with nothing there it waits, up to 30 seconds, and
  answers with the first message that comes, or with none.

  Each message carries `ack`, the subject NATS acknowledges it on, which the application gives back
  unread. An acknowledgement is passed to NATS only when it names one of the proxy's own durable
  consumers, and is answered once NATS confirms it. A message nobody acknowledges comes again after
  the consumer's acknowledgement wait.

  A message whose headers or payload the proxy cannot read was not published by a proxy; it is
  terminated, so that it does not come again, and left out of the answer.
  """

  require Logger

  alias Ehos.BusProxy.{Config, Nats, Proxy}

  @max_messages 100
  @max_wait_ms 30_000
  @default_messages 10
  # How long the proxy waits for NATS to answer beyond the wait it asked for.
  @margin_ms 1_000
  @timeout 5_000
  @max_ack_bytes 512
  # One token of a subject, with no wildcard.
  @token ~r/\A[A-Za-z0-9_-]+\z/

  @doc "The longest a fetch may wait, in milliseconds."
  @spec max_wait_ms() :: pos_integer()
  def max_wait_ms, do: @max_wait_ms

  @doc """
  The next messages of the durable consumer `request`, the decoded body of `POST /v1/fetch`, names:
  `{:ok, %{"messages" => [...]}}`, with none when the wait ended first, or a refusal.
  """
  @spec fetch(Proxy.t(), term()) :: {:ok, map()} | Proxy.refusal()
  def fetch(%Proxy{} = proxy, request) do
    with {:ok, consumer, name, batch, wait} <- fetch_request(request),
         {:ok, durable} <- granted(proxy.config.consumers, consumer, name),
         :ok <- hold(proxy.polls, durable) do
      try do
        pulled(proxy, durable, batch, wait)
      after
        Registry.unregister(proxy.polls, durable)
      end
    end
  end

  @doc """
  Passes the acknowledgement `request`, the decoded body of `POST /v1/ack`, to NATS: `{:ok, %{}}`
  once NATS confirms it, or a refusal.
  """
  @spec ack(Proxy.t(), term()) :: {:ok, map()} | Proxy.refusal()
  def ack(%Proxy{} = proxy, request) do
    with {:ok, subject} <- ack_request(request),
         :ok <- own_ack(proxy.config.consumers, subject) do
      acknowledged(proxy, subject)
    end
  end

  defp acknowledged(proxy, subject) do
    case Nats.current().request(proxy.connection, subject, "+ACK", [], @timeout) do
      {:ok, _reply} -> {:ok, %{}}
      {:error, _failure} -> unavailable()
    end
  end

  defp fetch_request(%{"consumer" => consumer, "name" => name} = request)
       when is_binary(consumer) and is_binary(name) do
    batch = Map.get(request, "max_messages", @default_messages)
    wait = Map.get(request, "wait_ms", @max_wait_ms)

    if is_integer(batch) and batch in 1..@max_messages and is_integer(wait) and
         wait in 0..@max_wait_ms,
       do: {:ok, consumer, name, batch, wait},
       else:
         {:refused, 400, "invalid",
          "max_messages is 1 to #{@max_messages}, and wait_ms 0 to #{@max_wait_ms}"}
  end

  defp fetch_request(_request),
    do: {:refused, 400, "invalid", "a fetch names a consumer and a name, each a string"}

  defp granted(consumers, consumer, name) do
    case Map.fetch(consumers, {consumer, name}) do
      {:ok, durable} ->
        {:ok, durable}

      :error ->
        {:refused, 403, "not_granted",
         "#{consumer} is not granted #{name} for this application here"}
    end
  end

  defp hold(polls, durable) do
    case Registry.register(polls, durable, nil) do
      {:ok, _owner} ->
        :ok

      {:error, {:already_registered, _owner}} ->
        {:refused, 409, "busy",
         "a fetch for this consumer and name is already in progress; one is served at a time"}
    end
  end

  defp pulled(proxy, durable, batch, wait) do
    nats = Nats.current()
    inbox = Config.inbox_prefix(proxy.config) <> "fetch." <> unique()

    case nats.subscribe(proxy.connection, inbox) do
      {:ok, subscription} ->
        try do
          proxy
          |> taken(durable, inbox, subscription, {batch, wait})
          |> answered(proxy)
        after
          nats.unsubscribe(proxy.connection, subscription)
          drained(subscription)
        end

      {:error, _not_connected} ->
        unavailable()
    end
  end

  # What the consumer holds now; with nothing there, the first message within the wait.
  defp taken(proxy, durable, inbox, subscription, {batch, wait}) do
    case pull(proxy, durable, inbox, subscription, %{"batch" => batch, "no_wait" => true}, 0) do
      {:ok, []} when wait > 0 ->
        expires = wait * 1_000_000
        pull(proxy, durable, inbox, subscription, %{"batch" => 1, "expires" => expires}, wait)

      result ->
        result
    end
  end

  defp pull(proxy, durable, inbox, subscription, request, wait) do
    subject = "$JS.API.CONSUMER.MSG.NEXT.#{durable.stream}.#{durable.durable}"

    case Nats.current().publish(proxy.connection, subject, Jason.encode!(request), inbox) do
      :ok ->
        deadline = System.monotonic_time(:millisecond) + wait + @margin_ms + @timeout
        collected(subscription, request["batch"], deadline, [])

      {:error, _not_connected} ->
        {:error, :unavailable}
    end
  end

  # JetStream ends a pull that delivered fewer than asked with a status: 404 or 408 when there
  # is nothing more, 409 when it cannot serve it, 503 when no consumer answers.
  defp collected(_subscription, 0, _deadline, taken), do: {:ok, Enum.reverse(taken)}

  defp collected(subscription, left, deadline, taken) do
    wait = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:msg, %{sid: ^subscription, status: "100"}} ->
        collected(subscription, left, deadline, taken)

      {:msg, %{sid: ^subscription, status: "503"}} ->
        {:error, :unavailable}

      {:msg, %{sid: ^subscription, status: status}} when is_binary(status) ->
        {:ok, Enum.reverse(taken)}

      {:msg, %{sid: ^subscription} = message} ->
        collected(subscription, left - 1, deadline, [message | taken])
    after
      wait -> {:ok, Enum.reverse(taken)}
    end
  end

  defp answered({:ok, delivered}, proxy) do
    {:ok, %{"messages" => Enum.flat_map(delivered, &message(&1, proxy))}}
  end

  defp answered({:error, :unavailable}, _proxy), do: unavailable()

  defp message(%{topic: name, body: body, reply_to: ack} = delivered, proxy) do
    headers = Map.new(Map.get(delivered, :headers, []))

    with {:ok, %{} = payload} <- Jason.decode(body),
         %{"nats-msg-id" => id, "ehos-key" => key, "ehos-correlation-id" => correlation} <-
           headers do
      [
        %{
          "id" => id,
          "key" => key,
          "name" => name,
          "correlation_id" => correlation,
          "payload" => payload,
          "ack" => ack
        }
      ]
    else
      _unreadable ->
        Logger.warning("a message of #{name} was not published by a bus proxy; terminated")
        Nats.current().publish(proxy.connection, ack, "+TERM", nil)
        []
    end
  end

  defp message(_delivered, _proxy), do: []

  # What JetStream delivered after the subscription ended is not taken: it comes again after its
  # acknowledgement wait. A long-lived connection process must not keep it.
  defp drained(subscription) do
    receive do
      {:msg, %{sid: ^subscription}} -> drained(subscription)
    after
      0 -> :ok
    end
  end

  defp ack_request(%{"ack" => "$JS.ACK." <> _rest = subject})
       when byte_size(subject) <= @max_ack_bytes,
       do: {:ok, subject}

  defp ack_request(_request),
    do:
      {:refused, 400, "invalid",
       "an acknowledgement is the ack of a message this proxy handed out"}

  # NATS writes `$JS.ACK.<stream>.<consumer>.<delivered>.<stream seq>.<consumer seq>.<time>.<pending>`,
  # or, with a domain and an account's hash before the stream, 11 or 12 tokens.
  defp own_ack(consumers, subject) do
    tokens = String.split(subject, ".")

    pair =
      case tokens do
        ["$JS", "ACK", stream, durable, _, _, _, _, _] -> {stream, durable}
        ["$JS", "ACK", _domain, _hash, stream, durable, _, _, _, _, _ | _] -> {stream, durable}
        _other -> nil
      end

    if pair != nil and Enum.all?(Enum.drop(tokens, 2), &Regex.match?(@token, &1)) and
         Enum.any?(consumers, fn {_key, d} -> {d.stream, d.durable} == pair end),
       do: :ok,
       else:
         {:refused, 403, "not_granted",
          "the acknowledgement is not of a message of this application's consumers"}
  end

  defp unavailable,
    do: {:refused, 503, "unavailable", "NATS did not answer; try again"}

  defp unique, do: :crypto.strong_rand_bytes(12) |> Base.encode16(case: :lower)
end

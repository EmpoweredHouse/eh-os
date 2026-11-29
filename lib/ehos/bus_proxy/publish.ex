defmodule Ehos.BusProxy.Publish do
  @max_messages 100

  @moduledoc """
  Publishes a batch of an application's messages to JetStream, once each is checked against what is
  approved for the application in its environment (D-206, D-210).

  The batch is refused whole, before anything is published, as an error a new try does not
  correct: when it holds no message or more than #{@max_messages}, when a message cannot be read, when a name
  is not approved for the application, when a payload carries a field not approved for its name,
  and when a message, its payload and headers as NATS carries them, is over 256 KiB. Otherwise
  every message is published at once, with `Nats-Msg-Id` set to its id, and the batch is published
  once JetStream acknowledged each; a missing stream, a server that does not answer within 5
  seconds, or an acknowledgement JetStream refuses is an error a new try corrects, and the relay
  then publishes the batch again under the same ids. A message larger than the server takes is an
  error a new try does not correct, though the batch's other messages may be published already.
  """

  alias Ehos.BusProxy.{Nats, Proxy}

  @max_message_bytes 256 * 1024
  # `NATS/1.0\r\n` and the closing `\r\n` of a message's headers.
  @header_framing 12
  # The longest id, key or correlation a message may carry, each a NATS header's value.
  @max_header_bytes 512
  @timeout 5_000

  @doc "The most messages a batch may hold."
  @spec max_messages() :: pos_integer()
  def max_messages, do: @max_messages

  @doc """
  The longest body a batch may be: #{@max_messages} messages at the most a message may be, with
  room for each one's id, key, name and correlation.
  """
  @spec max_body_bytes() :: pos_integer()
  def max_body_bytes, do: @max_messages * (@max_message_bytes + 4 * 1024)

  @doc """
  Publishes the batch `request`, the decoded body of `POST /v1/publish`, for `proxy`: `{:ok,
  answer}` once JetStream holds each message, or a refusal.
  """
  @spec publish(Proxy.t(), term()) :: {:ok, map()} | Proxy.refusal()
  def publish(%Proxy{} = proxy, request) do
    with {:ok, messages} <- messages(request),
         {:ok, outgoing} <- checked(messages, proxy.config.publishes) do
      published(proxy, outgoing)
    end
  end

  defp messages(%{"messages" => [_ | _] = messages}) when length(messages) <= @max_messages,
    do: {:ok, messages}

  defp messages(%{"messages" => [_ | _]}),
    do:
      {:refused, 413, "too_many",
       "a batch holds at most #{@max_messages} messages; publish it in smaller batches"}

  defp messages(_request),
    do:
      {:refused, 400, "invalid",
       ~s(the body must be {"messages": [...]} with at least one message)}

  defp checked(messages, publishes) do
    messages
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {message, index}, {:ok, taken} ->
      case outgoing(message, publishes) do
        {:ok, outgoing} ->
          {:cont, {:ok, [outgoing | taken]}}

        {:refused, status, reason, text} ->
          {:halt, {:refused, status, reason, "message #{index}: #{text}"}}
      end
    end)
    |> then(fn
      {:ok, taken} -> {:ok, Enum.reverse(taken)}
      refused -> refused
    end)
  end

  defp outgoing(
         %{
           "id" => id,
           "key" => key,
           "name" => name,
           "correlation_id" => correlation,
           "payload" => %{} = payload
         },
         publishes
       ) do
    with :ok <- header_values([{"id", id}, {"key", key}, {"correlation_id", correlation}]),
         {:ok, fields} <- approved_name(publishes, name),
         :ok <- approved_fields(payload, fields, name) do
      sized(%{
        subject: name,
        body: Jason.encode!(payload),
        headers: [{"Nats-Msg-Id", id}, {"Ehos-Key", key}, {"Ehos-Correlation-Id", correlation}]
      })
    end
  end

  defp outgoing(_message, _publishes),
    do:
      {:refused, 400, "invalid",
       "a message holds id, key, name and correlation_id, each a string, and payload, a JSON object"}

  # Each travels as a header's value, which cannot hold a space or a line break.
  defp header_values(values) do
    case Enum.find(values, fn {_field, value} -> not header_value?(value) end) do
      nil ->
        :ok

      {field, _value} ->
        {:refused, 400, "invalid",
         "#{field} must be 1 to #{@max_header_bytes} visible ASCII characters, with no space"}
    end
  end

  defp header_value?(value) when is_binary(value) and byte_size(value) in 1..@max_header_bytes,
    do: value |> :binary.bin_to_list() |> Enum.all?(&(&1 in 0x21..0x7E))

  defp header_value?(_value), do: false

  defp approved_name(publishes, name) when is_binary(name) do
    case Map.fetch(publishes, name) do
      {:ok, fields} ->
        {:ok, fields}

      :error ->
        {:refused, 403, "not_approved",
         "#{Proxy.shown(name)} is not approved for this application here"}
    end
  end

  defp approved_name(_publishes, _name),
    do: {:refused, 400, "invalid", "name must be a string"}

  defp approved_fields(payload, fields, name) do
    case payload |> Map.keys() |> Enum.sort() |> Enum.reject(&MapSet.member?(fields, &1)) do
      [] ->
        :ok

      [field | _rest] ->
        {:refused, 403, "not_approved",
         "the field #{inspect(Proxy.shown(field))} is not approved for #{name}"}
    end
  end

  defp sized(%{body: body, headers: headers} = outgoing) do
    # Each header as NATS frames it, `name: value\r\n`, within the block's framing.
    header_bytes =
      Enum.reduce(headers, @header_framing, fn {k, v}, sum ->
        sum + byte_size(k) + byte_size(v) + 4
      end)

    if byte_size(body) + header_bytes <= @max_message_bytes,
      do: {:ok, outgoing},
      else:
        {:refused, 413, "too_large",
         "a message, its payload and headers, is at most #{div(@max_message_bytes, 1024)} KiB"}
  end

  defp published(proxy, outgoing) do
    nats = Nats.current()

    outgoing
    |> Task.async_stream(
      fn message ->
        nats.request(proxy.connection, message.subject, message.body, message.headers, @timeout)
      end,
      max_concurrency: @max_messages,
      timeout: @timeout + 1_000,
      on_timeout: :kill_task
    )
    |> Enum.zip(outgoing)
    |> Enum.find_value({:ok, %{"published" => length(outgoing)}}, fn {answer, message} ->
      unavailable(answer, message.subject)
    end)
  end

  defp unavailable({:ok, {:ok, reply}}, subject) do
    case Jason.decode(reply) do
      {:ok, %{"error" => %{} = error}} ->
        {:refused, 503, "unavailable",
         "JetStream did not take a message of #{subject}: #{error["description"] || "no reason given"}"}

      {:ok, %{"stream" => _stream}} ->
        nil

      _other ->
        {:refused, 503, "unavailable", "JetStream did not acknowledge a message of #{subject}"}
    end
  end

  defp unavailable({:ok, {:error, :no_responders}}, subject),
    do: {:refused, 503, "unavailable", "no stream takes #{subject} yet"}

  defp unavailable({:ok, {:error, :too_large}}, subject),
    do:
      {:refused, 413, "too_large", "a message of #{subject} is larger than the NATS server takes"}

  defp unavailable({:ok, {:error, :refused}}, subject),
    do: {:refused, 503, "unavailable", "NATS refused to send a message of #{subject}"}

  defp unavailable({:ok, {:error, _failure}}, _subject),
    do:
      {:refused, 503, "unavailable", "NATS did not answer within #{div(@timeout, 1000)} seconds"}

  defp unavailable({:exit, _reason}, _subject),
    do:
      {:refused, 503, "unavailable", "NATS did not answer within #{div(@timeout, 1000)} seconds"}
end

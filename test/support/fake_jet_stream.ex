defmodule Ehos.FakeJetStream do
  @moduledoc """
  An account's JetStream API, held in a process, for tests of the operator's streams and consumers
  (D-206): `stub/2` makes `Ehos.Operator.Nats.ConnectorMock` open a connection as the account and
  answer its requests as NATS does, from what the process holds, and records each write. That NATS
  itself takes the requests is CI's Cluster job's (test/cluster/nats_streams_test.exs).
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions

  alias Ehos.Operator.Nats.ConnectorMock

  @doc """
  Starts the account holding `streams`, a map of each stream's name to its configuration and the
  names of its consumers, and stubs the connector with it. `:page` is the most names one answer
  lists; `:refuse` a subject the account answers with an error.
  """
  @spec stub(%{String.t() => {map(), [String.t()]}}, keyword()) :: pid()
  def stub(streams, opts \\ []) do
    held =
      Map.new(streams, fn {name, {config, consumers}} ->
        {name, %{config: config, consumers: Map.new(consumers, &{&1, %{}})}}
      end)

    {:ok, account} =
      Agent.start_link(fn -> %{streams: held, writes: [], opts: opts} end)

    connection = spawn(fn -> Process.sleep(:infinity) end)
    test = self()

    Hammox.stub(ConnectorMock, :connect, fn settings ->
      assert settings.no_responders
      send(test, {:connected_as, settings.jwt})
      {:ok, connection}
    end)

    Hammox.stub(ConnectorMock, :close, fn ^connection -> :ok end)

    Hammox.stub(ConnectorMock, :request, fn
      ^connection, subject, body, 5_000 ->
        Agent.get_and_update(account, &answer(&1, subject, IO.iodata_to_binary(body)))

      Ehos.Operator.Nats.Connection, "$SYS.REQ.ACCOUNT." <> _lookup, "", 5_000 ->
        {:ok, Keyword.fetch!(opts, :account_jwt)}
    end)

    account
  end

  @doc "The writes the account took, in order: `{:create_stream, config}` and the like."
  @spec writes(pid()) :: [tuple()]
  def writes(account), do: Agent.get(account, &Enum.reverse(&1.writes))

  @doc "Each stream the account holds, with its configuration and its consumers' configurations."
  @spec streams(pid()) :: %{String.t() => %{config: map(), consumers: map()}}
  def streams(account), do: Agent.get(account, & &1.streams)

  defp answer(%{opts: opts} = state, subject, body) do
    cond do
      opts[:unanswered] && String.starts_with?(subject, opts[:unanswered]) ->
        {{:error, :timeout}, state}

      opts[:no_jetstream] ->
        {{:error, :no_responders}, state}

      opts[:refuse] && String.starts_with?(subject, opts[:refuse]) ->
        {refusal("insufficient resources"), state}

      String.starts_with?(subject, "$JS.API.STREAM.CREATE.") and
          map_size(state.streams) >= Keyword.get(opts, :max_streams, 1024) ->
        {refusal("maximum number of streams reached"), state}

      String.starts_with?(subject, "$JS.API.CONSUMER.CREATE.") and
          consumers(state) >= Keyword.get(opts, :max_consumers, 1024) ->
        {refusal("maximum consumers limit reached"), state}

      true ->
        handle(String.split(subject, "."), body, state)
    end
  end

  defp consumers(state),
    do: state.streams |> Map.values() |> Enum.map(&map_size(&1.consumers)) |> Enum.sum()

  defp refusal(description),
    do: {:ok, Jason.encode!(%{"error" => %{"code" => 400, "description" => description}})}

  defp handle(["$JS", "API", "STREAM", "NAMES"], body, state),
    do: page(Map.keys(state.streams) ++ Map.keys(gone(state)), "streams", body, state)

  defp handle(["$JS", "API", "STREAM", "INFO", name], "", state) do
    case state.streams[name] do
      nil -> {not_found("stream"), state}
      %{config: config} -> {json(%{"config" => config}), state}
    end
  end

  defp handle(["$JS", "API", "STREAM", "CREATE", name], body, state) do
    config = Jason.decode!(body)
    assert config["name"] == name
    stream = %{config: config, consumers: %{}}

    {json(%{"config" => config}),
     write(put_in(state.streams[name], stream), {:create_stream, config})}
  end

  defp handle(["$JS", "API", "STREAM", "UPDATE", name], body, state) do
    config = Jason.decode!(body)

    {json(%{"config" => config}),
     write(put_in(state.streams[name].config, config), {:update_stream, config})}
  end

  defp handle(["$JS", "API", "STREAM", "DELETE", name], "", state) do
    case state.streams[name] do
      nil ->
        {not_found("stream"), state}

      _ ->
        {json(%{"success" => true}),
         write(%{state | streams: Map.delete(state.streams, name)}, {:delete_stream, name})}
    end
  end

  defp handle(["$JS", "API", "CONSUMER", "NAMES", stream], body, state) do
    case state.streams[stream] do
      nil -> page(Map.fetch!(gone(state), stream), "consumers", body, state)
      %{consumers: consumers} -> page(Map.keys(consumers), "consumers", body, state)
    end
  end

  defp handle(["$JS", "API", "CONSUMER", "CREATE", stream, name], body, state) do
    %{"stream_name" => ^stream, "config" => config, "action" => "create"} = Jason.decode!(body)
    assert config["durable_name"] == name

    {json(%{"name" => name}),
     write(
       put_in(state.streams[stream].consumers[name], config),
       {:create_consumer, stream, config}
     )}
  end

  defp handle(["$JS", "API", "CONSUMER", "DELETE", stream, name], "", state) do
    {json(%{"success" => true}),
     write(
       update_in(state.streams[stream].consumers, &Map.delete(&1, name)),
       {:delete_consumer, stream, name}
     )}
  end

  defp page(names, key, body, state) do
    %{"offset" => offset} = Jason.decode!(body)
    size = state.opts[:page] || 1024
    names = Enum.sort(names)

    {json(%{
       key => Enum.slice(names, offset, size),
       "total" => length(names),
       "offset" => offset
     }), state}
  end

  defp gone(state), do: Keyword.get(state.opts, :gone, %{})

  defp write(state, write), do: %{state | writes: [write | state.writes]}

  defp json(reply), do: {:ok, Jason.encode!(reply)}

  defp not_found(what),
    do: {:ok, Jason.encode!(%{"error" => %{"code" => 404, "description" => "#{what} not found"}})}
end

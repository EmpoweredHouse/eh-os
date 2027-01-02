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
  names of its consumers, and stubs the connector with it. It also stubs the monotonic time of
  `Ehos.ClockMock`, which stands still but for what `:slow` adds to it: a pass has the same time on a
  busy machine, and no test waits for it (#2788). Options:

    * `:page` — the most names one answer lists;
    * `:refuse` — a subject the account answers with an error;
    * `:max_streams`, `:max_consumers` — the account's limits, past which it refuses to make one;
    * `:unanswered` — a subject no answer comes to, as when the server stalls;
    * `:no_jetstream` — nothing answers the account's JetStream API;
    * `:gone` — streams listed with their consumers, each a name or `{name, config}`, or
      `:not_found`, that are gone once a pass asks after them;
    * `:account_jwt` — the account's JWT, which the server's resolver answers the operator's
      lookup with;
    * `:state` — each stream's `state`, as `$JS.API.STREAM.INFO` answers it, by its name; an
      empty stream's otherwise;
    * `:consumer_info` — what `$JS.API.CONSUMER.INFO` answers of a consumer, by `{stream, name}`,
      or `:gone` for one the server lists and no longer holds; nothing waiting otherwise;
    * `:messages` — each stream's messages, by its name: `{seq, subject, data, headers}`, which
      `$JS.API.STREAM.MSG.GET` gives and a publish adds to, also of a stream a pass makes (D-216);
    * `:full` — a stream that refuses what is published to it, as one full that discards new;
    * `:max_payload` — the bytes past which a body is not sent, as gnat refuses one larger than
      the server's `max_payload`;
    * `:slow` — `{subject, milliseconds}`: a subject the account answers only after that long, as
      a server that answers slowly, by the clock `stub/2` sets;
    * `:no_metadata` — the account keeps no consumer's metadata, as a server before 2.10.
  """
  @spec stub(%{String.t() => {map(), [String.t()]}}, keyword()) :: pid()
  def stub(streams, opts \\ []) do
    held =
      Map.new(streams, fn {name, {config, consumers}} ->
        messages =
          for {seq, subject, data, headers} <- get_in(opts, [:messages, name]) || [],
              do: %{seq: seq, subject: subject, data: data, headers: headers}

        {name,
         %{
           config: config,
           consumers: Map.new(consumers, &consumer_held/1),
           messages: messages,
           last: Enum.reduce(messages, 0, &max(&1.seq, &2))
         }}
      end)

    {:ok, account} =
      Agent.start_link(fn -> %{streams: held, writes: [], reads: [], opts: opts, elapsed: 0} end)

    Hammox.stub(Ehos.ClockMock, :monotonic_ms, fn -> elapsed(account) end)

    connection = spawn(fn -> Process.sleep(:infinity) end)
    test = self()

    Hammox.stub(ConnectorMock, :connect, fn settings ->
      assert settings.no_responders
      send(test, {:connected_as, settings.jwt})
      {:ok, connection}
    end)

    Hammox.stub(ConnectorMock, :close, fn ^connection -> :ok end)

    Hammox.stub(ConnectorMock, :publish, fn ^connection, subject, body, headers, 5_000 ->
      Agent.get_and_update(account, &published(&1, subject, IO.iodata_to_binary(body), headers))
    end)

    Hammox.stub(ConnectorMock, :request, fn
      ^connection, subject, body, 5_000 ->
        slowly(account, opts[:slow], subject)
        Agent.get_and_update(account, &answer(&1, subject, IO.iodata_to_binary(body)))

      Ehos.Operator.Nats.Connection, "$SYS.REQ.ACCOUNT." <> _lookup, "", 5_000 ->
        {:ok, Keyword.fetch!(opts, :account_jwt)}
    end)

    account
  end

  @doc "The messages `stream` holds, in order: `%{seq, subject, data, headers}`."
  @spec messages(pid(), String.t()) :: [map()]
  def messages(account, stream), do: Agent.get(account, &(&1.streams[stream][:messages] || []))

  @doc "The writes the account took, in order: `{:create_stream, config}` and the like."
  @spec writes(pid()) :: [tuple()]
  def writes(account), do: Agent.get(account, &Enum.reverse(&1.writes))

  @doc "The messages the account was asked for, in order: `{stream, seq}`."
  @spec reads(pid()) :: [{String.t(), pos_integer()}]
  def reads(account), do: Agent.get(account, &Enum.reverse(&1.reads))

  @doc "Each stream the account holds, with its configuration and its consumers' configurations."
  @spec streams(pid()) :: %{String.t() => %{config: map(), consumers: map()}}
  def streams(account), do: Agent.get(account, & &1.streams)

  @doc "Answers again the subject the account was started with as `:unanswered`, as after a stall."
  @spec answer(pid()) :: :ok
  def answer(account), do: Agent.update(account, &put_in(&1.opts[:unanswered], nil))

  @doc "The milliseconds the account has taken to answer: what the clock `stub/2` sets says."
  @spec elapsed(pid()) :: non_neg_integer()
  def elapsed(account), do: Agent.get(account, & &1.elapsed)

  defp slowly(account, {prefix, milliseconds}, subject) do
    if prefixed?(subject, prefix),
      do: Agent.update(account, &%{&1 | elapsed: &1.elapsed + milliseconds})
  end

  defp slowly(_account, nil, _subject), do: :ok

  defp answer(state, subject, body) do
    case failure(state, subject) do
      nil -> handle(String.split(subject, "."), body, state)
      failure -> {failure, state}
    end
  end

  # What the account answers in place of the request, as its options say, or `nil`.
  defp failure(%{opts: opts} = state, subject) do
    cond do
      prefixed?(subject, opts[:unanswered]) ->
        {:error, :timeout}

      opts[:no_jetstream] ->
        {:error, :no_responders}

      prefixed?(subject, opts[:refuse]) ->
        refusal("insufficient resources")

      at_limit?(state, subject, "STREAM", :max_streams) ->
        refusal("maximum number of streams reached")

      at_limit?(state, subject, "CONSUMER", :max_consumers) ->
        refusal("maximum consumers limit reached")

      true ->
        nil
    end
  end

  defp prefixed?(_subject, nil), do: false
  defp prefixed?(subject, prefix), do: String.starts_with?(subject, prefix)

  defp at_limit?(state, subject, kind, limit) do
    held = if kind == "STREAM", do: map_size(state.streams), else: consumers(state)
    prefixed?(subject, "$JS.API.#{kind}.CREATE.") and held >= Keyword.get(state.opts, limit, 1024)
  end

  defp consumers(state),
    do: state.streams |> Map.values() |> Enum.map(&map_size(&1.consumers)) |> Enum.sum()

  defp refusal(description),
    do: {:ok, Jason.encode!(%{"error" => %{"code" => 400, "description" => description}})}

  defp handle(["$JS", "API", "STREAM", "NAMES"], body, state),
    do: page(Map.keys(state.streams) ++ Map.keys(gone(state)), "streams", body, state)

  # As NATS does, with its state also when no subjects filter is given (#2123), and the count of
  # each subject the filter matches when one is (#2122).
  defp handle(["$JS", "API", "STREAM", "INFO", name], body, state) do
    filter = if body != "", do: Map.fetch!(Jason.decode!(body), "subjects_filter")

    case state.streams[name] do
      nil ->
        {not_found("stream"), state}

      %{config: config} = stream ->
        held = get_in(state.opts, [:state, name]) || held_state(stream, filter)
        info = %{"config" => config, "state" => held, "created" => stream[:created]}
        {json(Map.reject(info, &match?({_key, nil}, &1))), state}
    end
  end

  defp handle(["$JS", "API", "STREAM", "MSG", "GET", name], body, state) do
    query = Jason.decode!(body)
    state = %{state | reads: [{name, query["seq"]} | state.reads]}

    found =
      case state.streams[name] do
        nil ->
          nil

        stream ->
          Enum.find(stream.messages, &asked?(&1, query))
      end

    case found do
      nil -> {not_found("message"), state}
      message -> {json(%{"message" => wire(message)}), state}
    end
  end

  defp handle(["$JS", "API", "STREAM", "MSG", "DELETE", name], body, state) do
    %{"seq" => seq} = Jason.decode!(body)

    case state.streams[name] do
      %{messages: messages} = stream ->
        if Enum.any?(messages, &(&1.seq == seq)) do
          {deleted, kept} = Enum.split_with(messages, &(&1.seq == seq))

          stream =
            Map.merge(stream, %{messages: kept, deleted: Map.get(stream, :deleted, []) ++ deleted})

          {json(%{"success" => true}),
           write(put_in(state.streams[name], stream), {:delete_message, name, seq})}
        else
          {not_found("message"), state}
        end

      nil ->
        {not_found("stream"), state}
    end
  end

  defp handle(["$JS", "API", "CONSUMER", "INFO", stream, name], "", state) do
    case state.streams[stream] do
      %{consumers: %{^name => config}} ->
        consumer_info(
          config,
          Map.get(state.opts[:consumer_info] || %{}, {stream, name}, %{}),
          state
        )

      _none ->
        {not_found("consumer"), state}
    end
  end

  defp handle(["$JS", "API", "STREAM", "CREATE", name], body, state) do
    config = Jason.decode!(body)
    assert config["name"] == name

    # A stream made holds what `:messages` names for it, as what reached it before a pass reads it.
    messages =
      for {seq, subject, data, headers} <- get_in(state.opts, [:messages, name]) || [],
          do: %{seq: seq, subject: subject, data: data, headers: headers}

    stream = %{
      config: config,
      consumers: %{},
      messages: messages,
      last: length(messages),
      created: "2026-11-28T12:00:00.#{System.unique_integer([:positive])}Z"
    }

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
      nil -> gone_consumers(gone(state)[stream], body, state)
      %{consumers: consumers} -> page(Map.keys(consumers), "consumers", body, state)
    end
  end

  # Each consumer as NATS lists it, with its configuration and, from `:consumer_info`, when NATS
  # made it.
  defp handle(["$JS", "API", "CONSUMER", "LIST", stream], body, state) do
    case state.streams[stream] do
      nil ->
        gone_infos(gone(state)[stream], body, state)

      %{consumers: consumers} ->
        infos = for {name, config} <- consumers, do: listed(stream, name, config, state)
        page(infos, "consumers", body, state)
    end
  end

  # As NATS answers it, with the configuration it holds; D-226: one that keeps no metadata, as a
  # server before 2.10, drops it.
  defp handle(["$JS", "API", "CONSUMER", "CREATE", stream, name], body, state) do
    %{"stream_name" => ^stream, "config" => config, "action" => action} = Jason.decode!(body)
    assert config["durable_name"] == name
    assert action in ["create", "update"]
    config = if state.opts[:no_metadata], do: Map.delete(config, "metadata"), else: config

    {json(%{"stream_name" => stream, "name" => name, "config" => config}),
     write(
       put_in(state.streams[stream].consumers[name], config),
       {String.to_atom(action <> "_consumer"), stream, config}
     )}
  end

  defp handle(["$JS", "API", "STREAM", "PURGE", name], body, state) do
    %{"filter" => filter} = Jason.decode!(body)

    case state.streams[name] do
      nil ->
        {not_found("stream"), state}

      stream ->
        {purged, kept} = Enum.split_with(stream.messages, &matches?(&1.subject, filter))

        {json(%{"success" => true, "purged" => length(purged)}),
         write(put_in(state.streams[name].messages, kept), {:purge_stream, name, filter})}
    end
  end

  defp handle(["$JS", "API", "CONSUMER", "DELETE", stream, name], "", state) do
    {json(%{"success" => true}),
     write(
       update_in(state.streams[stream].consumers, &Map.delete(&1, name)),
       {:delete_consumer, stream, name}
     )}
  end

  # A consumer named alone holds nothing of its configuration; one given with it holds that.
  defp consumer_held({name, config}), do: {name, config}
  defp consumer_held(name), do: {name, %{}}

  defp held_state(%{messages: [_ | _] = messages}, filter) do
    %{
      "messages" => length(messages),
      "bytes" => 0,
      "first_seq" => messages |> Enum.map(& &1.seq) |> Enum.min(),
      "last_seq" => messages |> Enum.map(& &1.seq) |> Enum.max()
    }
    |> then(fn held ->
      if filter,
        do:
          Map.put(
            held,
            "subjects",
            messages
            |> Enum.filter(&matches?(&1.subject, filter))
            |> Enum.frequencies_by(& &1.subject)
          ),
        else: held
    end)
  end

  defp held_state(stream, _filter),
    do: %{
      "messages" => 0,
      "bytes" => 0,
      "first_seq" => stream[:last] + 1,
      "last_seq" => stream[:last] || 0
    }

  # A publish goes to the stream whose subjects match it, and is answered with its sequence.
  defp published(state, subject, body, headers) do
    case Enum.find(state.streams, fn {_name, stream} ->
           Enum.any?(stream.config["subjects"] || [], &matches?(subject, &1))
         end) do
      nil ->
        {{:error, :no_responders}, state}

      {name, stream} ->
        repeat = repeat(stream, headers)

        cond do
          byte_size(body) > Keyword.get(state.opts, :max_payload, 1_048_576) ->
            {{:error, :too_large}, state}

          name in List.wrap(state.opts[:full]) ->
            {{:ok,
              Jason.encode!(%{
                "error" => %{"code" => 400, "description" => "maximum bytes exceeded"}
              })}, state}

          # A stream keeps one message of an id, as JetStream does within its window.
          repeat != nil ->
            {{:ok, Jason.encode!(%{"stream" => name, "seq" => repeat.seq, "duplicate" => true})},
             state}

          true ->
            seq = stream.last + 1
            message = %{seq: seq, subject: subject, data: body, headers: headers}
            stream = %{stream | messages: stream.messages ++ [message], last: seq}

            {{:ok, Jason.encode!(%{"stream" => name, "seq" => seq})},
             write(put_in(state.streams[name], stream), {:publish, subject, headers})}
        end
    end
  end

  # JetStream remembers an id after its message is deleted; the fake, for as long as it runs.
  defp repeat(stream, headers) do
    case List.keyfind(headers || [], "Nats-Msg-Id", 0) do
      nil ->
        nil

      id ->
        Enum.find(
          stream.messages ++ Map.get(stream, :deleted, []),
          &(List.keyfind(&1.headers || [], "Nats-Msg-Id", 0) == id)
        )
    end
  end

  defp wire(message) do
    block =
      case message.headers do
        [] ->
          nil

        headers ->
          "NATS/1.0\r\n" <>
            Enum.map_join(headers, "", fn {k, v} -> "#{k}: #{v}\r\n" end) <> "\r\n"
      end

    %{
      "subject" => message.subject,
      "seq" => message.seq,
      "time" => "2026-11-28T11:00:00.123456789Z",
      "data" => Base.encode64(message.data)
    }
    |> then(&if(block, do: Map.put(&1, "hdrs", Base.encode64(block)), else: &1))
  end

  # NATS's subject matching: `*` one token, `>` the rest.
  defp matches?(subject, filter),
    do: tokens(String.split(subject, "."), String.split(filter, "."))

  defp tokens(_rest, [">"]), do: true
  defp tokens([_ | subject], ["*" | filter]), do: tokens(subject, filter)
  defp tokens([token | subject], [token | filter]), do: tokens(subject, filter)
  defp tokens([], []), do: true
  defp tokens(_subject, _filter), do: false

  defp page(names, key, body, state) do
    %{"offset" => offset} = Jason.decode!(body)
    size = state.opts[:page] || 1024
    names = Enum.sort_by(names, &if(is_map(&1), do: &1["name"], else: &1))

    {json(%{
       key => Enum.slice(names, offset, size),
       "total" => length(names),
       "offset" => offset
     }), state}
  end

  defp gone(state), do: Keyword.get(state.opts, :gone, %{})

  # A stream gone before its consumers are listed is not found.
  defp gone_consumers(:not_found, _body, state), do: {not_found("stream"), state}

  defp gone_consumers(names, body, state) when is_list(names),
    do: page(Enum.map(names, &gone_name/1), "consumers", body, state)

  defp gone_consumers(names, body, state), do: page(names, "consumers", body, state)

  defp gone_name({name, _config}), do: name
  defp gone_name(name), do: name

  # A consumer as CONSUMER.LIST answers it, with when NATS made it from `:consumer_info`.
  defp listed(stream, name, config, state) do
    answered = Map.get(state.opts[:consumer_info] || %{}, {stream, name}, %{})
    created = if is_map(answered), do: Map.take(answered, ["created"]), else: %{}
    Map.merge(created, %{"name" => name, "config" => config})
  end

  defp gone_infos(:not_found, _body, state), do: {not_found("stream"), state}

  defp gone_infos(names, body, state),
    do: page(Enum.map(names || [], &gone_info/1), "consumers", body, state)

  defp gone_info({name, config}), do: %{"name" => name, "config" => config}
  defp gone_info(name), do: %{"name" => name, "config" => %{}}

  defp write(state, write), do: %{state | writes: [write | state.writes]}

  defp json(reply), do: {:ok, Jason.encode!(reply)}

  defp not_found(what),
    do: {:ok, Jason.encode!(%{"error" => %{"code" => 404, "description" => "#{what} not found"}})}

  defp asked?(message, %{"next_by_subj" => subject, "seq" => seq}) when is_binary(subject),
    do: message.seq >= seq and matches?(message.subject, subject)

  defp asked?(message, query), do: message.seq == query["seq"]

  defp consumer_info(_config, :gone, state), do: {not_found("consumer"), state}

  defp consumer_info(config, answered, state) do
    info =
      Map.merge(
        %{
          "num_pending" => 0,
          "num_ack_pending" => 0,
          "num_redelivered" => 0,
          "ack_floor" => %{"consumer_seq" => 0, "stream_seq" => 0}
        },
        answered
      )

    {json(Map.put(info, "config", config)), state}
  end
end

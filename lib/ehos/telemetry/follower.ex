defmodule Ehos.Telemetry.Follower do
  @moduledoc """
  One live tail of the logs, for one subscriber: the console's Logs view, or a request to the API
  (D-97, #464). Started by `Ehos.Telemetry.follow/4` once it has checked the reading.

  It holds the store's tail and sends the subscriber the lines as they come, as
  `{Ehos.Telemetry, follower, {:lines, lines}}`, newest last. It ends with
  `{Ehos.Telemetry, follower, {:end, reason}}`, the reason one of:

    * `:refused` - the binding that let it read is gone; it is asked again every 15 seconds, and
      the refusal is recorded;
    * `:expired` - an hour has passed;
    * `:credential_expired` - what opened it, the API's credential, has expired (D-97's
      clarification); a client renews it and resumes;
    * `:unavailable` - the store did not answer, stopped answering, or sent a line past the bound;
    * `:too_slow` - the subscriber did not take the lines as fast as they came.

  It ends without a word when the subscriber goes, and dies when the store has not begun its
  answer within 10 seconds: a subscriber that monitors it learns of that too. Each principal's
  tails are registered under their id in `Ehos.Telemetry.Followers`; a follower that finds itself
  past the principal's limit there does not start, so two asked for at once cannot both pass it.
  A tail is recorded once: allowed when the store answers, refused when it says it cannot or when
  the binding goes; a store that never begins its answer leaves no record. A refusal past the
  limit is `Ehos.Telemetry.follow/4`'s to record.
  """

  use GenServer, restart: :temporary

  alias Ehos.Telemetry.Store

  @check_every :timer.seconds(15)
  @lasts :timer.hours(1)

  # Messages a subscriber may have waiting, each a chunk's lines, or memory it may hold, before
  # it is let go: a reader that does not keep up must not take the node's memory.
  @max_waiting 1_000
  @max_memory 64 * 1024 * 1024

  # The most of one line the follower holds before its end comes: far more than the store keeps.
  @max_line_bytes 1024 * 1024

  # How long the store has to begin its answer: a tail's wait for lines has no bound, its first
  # answer does.
  @answer_within :timer.seconds(10)

  @typedoc "What a follower needs, from `Ehos.Telemetry.follow/4`."
  @type spec :: %{
          callers: [pid()],
          subscriber: pid(),
          principal_id: Ecto.UUID.t(),
          max_tails: pos_integer(),
          tenant: Store.tenant(),
          stream: Store.stream(),
          logsql: String.t(),
          start_offset: non_neg_integer(),
          ends_at: integer() | nil,
          still_allowed?: (-> boolean()),
          record: (:allowed | {:refused, atom()} -> term())
        }

  @doc false
  def start_link(spec), do: GenServer.start_link(__MODULE__, spec)

  @doc "How long a tail lasts, and how often it asks again whether it may (D-97)."
  @spec bounds() :: %{lasts: pos_integer(), check_every: pos_integer()}
  def bounds, do: %{lasts: lasts(), check_every: check_every()}

  @doc """
  Ends `follower`'s tail. It does not wait on the follower, which may be waiting on the store: the
  follower stops itself once its callback returns, so it never dies in the middle of a write to the
  database, which would take the connection with it. A line already on its way may still reach the
  subscriber, which ignores a tail it let go of.
  """
  @spec stop(pid()) :: :ok
  def stop(follower), do: GenServer.cast(follower, :stop)

  @impl true
  def init(spec) do
    # As a Task would: whoever started it is its caller, for the test sandboxes that follow them.
    Process.put(:"$callers", spec.callers)
    {:ok, _owner} = Registry.register(Ehos.Telemetry.Followers, spec.principal_id, nil)

    # Registered first, then counted: of two started at once, neither passes the limit unseen.
    # The refusal is recorded by whoever asked: init runs in the supervisor's start, which every
    # Stop waits behind, and a write to the database there would hold them all.
    if Registry.count_match(Ehos.Telemetry.Followers, spec.principal_id, :_) > spec.max_tails do
      {:stop, :too_many_tails}
    else
      _ref = Process.monitor(spec.subscriber)
      {:ok, %{spec: spec, response: nil, rest: ""}, {:continue, :tail}}
    end
  end

  @impl true
  def handle_continue(:tail, %{spec: spec} = state) do
    # Nothing else is handled while the store is asked, so a store that never answers ends it.
    {:ok, deadline} = :timer.kill_after(answer_within())
    tail = Store.current().tail(spec.tenant, spec.stream, spec.logsql, spec.start_offset)
    {:ok, :cancel} = :timer.cancel(deadline)

    case tail do
      {:ok, response} ->
        _ = spec.record.(:allowed)
        _check = Process.send_after(self(), :check, check_every())
        {lasts, reason} = lasts(spec.ends_at)
        _end = Process.send_after(self(), {:ends, reason}, lasts)
        {:noreply, %{state | response: response}}

      {:error, :unavailable} ->
        _ = spec.record.({:refused, :unavailable})
        finish(state, :unavailable)
    end
  end

  @impl true
  def handle_cast(:stop, state), do: {:stop, :normal, state}

  @impl true
  def handle_info(:check, %{spec: spec} = state) do
    if spec.still_allowed?.() do
      _check = Process.send_after(self(), :check, check_every())
      {:noreply, state}
    else
      _ = spec.record.({:refused, :missing_capability})
      finish(state, :refused)
    end
  end

  def handle_info({:ends, reason}, state), do: finish(state, reason)

  def handle_info(
        {:DOWN, _ref, :process, subscriber, _reason},
        %{spec: %{subscriber: subscriber}} = state
      ),
      do: {:stop, :normal, state}

  def handle_info(message, %{response: %Req.Response{} = response} = state) do
    case Req.parse_message(response, message) do
      {:ok, parts} -> Enum.reduce_while(parts, {:noreply, state}, &part/2)
      {:error, _exception} -> finish(state, :unavailable)
      :unknown -> {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  # The reply comes in chunks, which need not end where a line does.
  defp part({:data, data}, {:noreply, state}) do
    [rest | complete] = String.split(state.rest <> data, "\n") |> Enum.reverse()
    lines = complete |> Enum.reverse() |> Enum.map(&Store.line/1) |> Enum.reject(&is_nil/1)
    state = %{state | rest: rest}

    cond do
      # Nothing goes out past what opened the tail, whatever the order of the store's chunks and
      # the timer that ends it.
      expired?(state.spec.ends_at) ->
        {:halt, finish(state, :credential_expired)}

      byte_size(rest) > @max_line_bytes ->
        {:halt, finish(state, :unavailable)}

      lines == [] ->
        {:cont, {:noreply, state}}

      behind?(state.spec.subscriber) ->
        {:halt, finish(state, :too_slow)}

      true ->
        send(state.spec.subscriber, {Ehos.Telemetry, self(), {:lines, lines}})
        {:cont, {:noreply, state}}
    end
  end

  # The store ended the reply: what came after its last line break is a line too.
  defp part(:done, {:noreply, state}) do
    line = Store.line(state.rest)

    if line && not expired?(state.spec.ends_at),
      do: send(state.spec.subscriber, {Ehos.Telemetry, self(), {:lines, [line]}})

    {:halt, finish(%{state | rest: ""}, closed_reason(state.spec.ends_at))}
  end

  defp part(_other, acc), do: {:cont, acc}

  # Lines held are mostly binaries off the process's heap, which :memory does not count: they are
  # added up, once a subscriber has a hundred chunks waiting, which a reader keeping up never has.
  defp behind?(pid) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, waiting} when waiting > @max_waiting -> true
      {:message_queue_len, waiting} when waiting > 100 -> held(pid) > @max_memory
      _keeping_up -> false
    end
  end

  defp held(pid) do
    case Process.info(pid, [:memory, :binary]) do
      [memory: memory, binary: binaries] ->
        memory + Enum.reduce(binaries, 0, fn {_id, size, _refs}, sum -> sum + size end)

      nil ->
        0
    end
  end

  defp finish(state, reason) do
    send(state.spec.subscriber, {Ehos.Telemetry, self(), {:end, reason}})
    {:stop, :normal, state}
  end

  @impl true
  def terminate(_reason, %{response: %Req.Response{} = response}) do
    _ = Req.cancel_async_response(response)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  # Shorter in tests, which wait for them.
  defp lasts, do: Application.get_env(:ehos, __MODULE__, [])[:lasts] || @lasts

  # The store closed its reply: the credential's end, if it has come, says more than the store's.
  defp closed_reason(ends_at),
    do: if(expired?(ends_at), do: :credential_expired, else: :unavailable)

  defp expired?(nil), do: false
  defp expired?(ends_at), do: Ehos.Clock.unix_now() >= ends_at

  # An hour, or less when what opened the tail ends sooner, and why it ends then.
  defp lasts(nil), do: {lasts(), :expired}

  defp lasts(ends_at) do
    left = max((ends_at - Ehos.Clock.unix_now()) * 1_000, 0)
    if left < lasts(), do: {left, :credential_expired}, else: {lasts(), :expired}
  end

  defp check_every, do: Application.get_env(:ehos, __MODULE__, [])[:check_every] || @check_every

  defp answer_within,
    do: Application.get_env(:ehos, __MODULE__, [])[:answer_within] || @answer_within
end

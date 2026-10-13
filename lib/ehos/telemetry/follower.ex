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
    * `:unavailable` - the store stopped answering;
    * `:too_slow` - the subscriber did not take the lines as fast as they came.

  It ends without a word when the subscriber goes. Each principal's tails are registered under
  their id in `Ehos.Telemetry.Followers`, so `Ehos.Telemetry.follow/4` can count them.
  """

  use GenServer, restart: :temporary

  alias Ehos.Telemetry.Store

  @check_every :timer.seconds(15)
  @lasts :timer.hours(1)

  # Lines a subscriber may have waiting before it is let go: a page's worth, many times over.
  @max_waiting 10_000

  @typedoc "What a follower needs, from `Ehos.Telemetry.follow/4`."
  @type spec :: %{
          callers: [pid()],
          subscriber: pid(),
          principal_id: Ecto.UUID.t(),
          tenant: Store.tenant(),
          stream: Store.stream(),
          logsql: String.t(),
          start_offset: non_neg_integer(),
          still_allowed?: (-> boolean()),
          refused: (-> term())
        }

  @doc false
  def start_link(spec), do: GenServer.start_link(__MODULE__, spec)

  @doc "How long a tail lasts, and how often it asks again whether it may (D-97)."
  @spec bounds() :: %{lasts: pos_integer(), check_every: pos_integer()}
  def bounds, do: %{lasts: lasts(), check_every: check_every()}

  @doc "Ends `follower`'s tail, and its subscriber hears nothing more."
  @spec stop(pid()) :: :ok
  def stop(follower) do
    GenServer.stop(follower, :normal)
  catch
    :exit, _gone -> :ok
  end

  @impl true
  def init(spec) do
    # As a Task would: whoever started it is its caller, for the test sandboxes that follow them.
    Process.put(:"$callers", spec.callers)
    {:ok, _owner} = Registry.register(Ehos.Telemetry.Followers, spec.principal_id, nil)
    _ref = Process.monitor(spec.subscriber)
    {:ok, %{spec: spec, response: nil, rest: ""}, {:continue, :tail}}
  end

  @impl true
  def handle_continue(:tail, %{spec: spec} = state) do
    case Store.tail(spec.tenant, spec.stream, spec.logsql, spec.start_offset) do
      {:ok, response} ->
        _check = Process.send_after(self(), :check, check_every())
        _end = Process.send_after(self(), :expired, lasts())
        {:noreply, %{state | response: response}}

      {:error, :unavailable} ->
        finish(state, :unavailable)
    end
  end

  @impl true
  def handle_info(:check, %{spec: spec} = state) do
    if spec.still_allowed?.() do
      _check = Process.send_after(self(), :check, check_every())
      {:noreply, state}
    else
      _ = spec.refused.()
      finish(state, :refused)
    end
  end

  def handle_info(:expired, state), do: finish(state, :expired)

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
      lines == [] ->
        {:cont, {:noreply, state}}

      waiting(state.spec.subscriber) > @max_waiting ->
        {:halt, finish(state, :too_slow)}

      true ->
        send(state.spec.subscriber, {Ehos.Telemetry, self(), {:lines, lines}})
        {:cont, {:noreply, state}}
    end
  end

  # The store ended the reply: what came after its last line break is a line too.
  defp part(:done, {:noreply, state}) do
    case Store.line(state.rest) do
      nil -> :ok
      line -> send(state.spec.subscriber, {Ehos.Telemetry, self(), {:lines, [line]}})
    end

    {:halt, finish(%{state | rest: ""}, :unavailable)}
  end

  defp part(_other, acc), do: {:cont, acc}

  defp waiting(pid) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, length} -> length
      nil -> 0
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
  defp check_every, do: Application.get_env(:ehos, __MODULE__, [])[:check_every] || @check_every
end

defmodule Ehos.Audit.Unrecorded do
  @moduledoc """
  Counts the refusals past the audit record's bound (D-145) on this node, and writes them once a
  minute to EHOS's own logs, never to the record.

  `Ehos.Audit.recordable?/1` counts each refusal against its keys and records none past 60 a
  minute of one. Without this count, an auditor could not tell a principal refused 61 times in a
  minute from one refused 60,000 times. Each refusal past the bound is counted here, by the key that
  was past it, and emitted as the `[:ehos, :audit, :unrecorded_refusal]` telemetry event. Every
  minute this node logs one warning for each key with its count: at most 100 keys, and the rest
  summed in one more line, so a loop over many credentials cannot flood the logs either. A count a
  node holds when it stops is lost.
  """

  use GenServer

  require Logger

  @event [:ehos, :audit, :unrecorded_refusal]
  @keys_logged 100

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The telemetry event emitted for each refusal past the bound, with its key."
  @spec event() :: [atom()]
  def event, do: @event

  @doc """
  Counts one refusal left unrecorded, by the key that was past its bound. The count is a cast, which
  never waits on the counter; a handler attached to the telemetry event runs in the caller, so it
  must not block. Without the counter running, it is only emitted as telemetry.
  """
  @spec count(String.t()) :: :ok
  def count(key) when is_binary(key) do
    :telemetry.execute(@event, %{count: 1}, %{key: key})
    GenServer.cast(__MODULE__, {:count, key})
  end

  @doc "Logs what has been counted since the last write, and starts again."
  @spec flush() :: :ok
  def flush do
    __MODULE__ |> GenServer.call(:take) |> log()
  end

  @doc false
  # The lines for `counts`, the keys with the most refusals first.
  @spec log(%{String.t() => pos_integer()}) :: :ok
  def log(counts) do
    {logged, rest} =
      counts
      |> Enum.sort_by(fn {key, count} -> {-count, key} end)
      |> Enum.split(@keys_logged)

    Enum.each(logged, fn {key, count} ->
      Logger.warning("#{count} refusals of #{key} past the audit record's bound, unrecorded")
    end)

    if rest != [] do
      Logger.warning(
        "#{rest |> Enum.map(&elem(&1, 1)) |> Enum.sum()} refusals of #{length(rest)} more keys " <>
          "past the audit record's bound, unrecorded"
      )
    end

    :ok
  end

  @impl true
  def init(opts) do
    # `flush: false`: what it counted is written only when asked (`flush/0`), as the tests do.
    _ =
      if Keyword.get(opts, :flush, true),
        do: :timer.send_interval(:timer.minutes(1), :flush)

    {:ok, %{}}
  end

  # The map is not bounded within a minute, only what is logged: each key is a credential EHOS
  # verified or a principal it knows, and Hammer's table already holds the same keys.
  @impl true
  def handle_cast({:count, key}, counts), do: {:noreply, Map.update(counts, key, 1, &(&1 + 1))}

  @impl true
  def handle_call(:take, _from, counts), do: {:reply, counts, %{}}

  @impl true
  def handle_info(:flush, counts) do
    log(counts)
    {:noreply, %{}}
  end
end

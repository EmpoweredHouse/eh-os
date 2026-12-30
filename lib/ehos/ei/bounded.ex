defmodule Ehos.Ei.Bounded do
  @moduledoc """
  Runs what the `ei` role does with one answer of an application, from its JSON to the page the
  recipient gets, in a process of its own that is killed past its limits (`limits/0`): its
  reductions, its milliseconds and its memory. The rest of the role holds the two texts alone, so
  no answer of an application holds a replica or fills its memory.
  """

  # About 5 times what the costliest page an application's engine writes takes, 1 MiB of short
  # identifiers that each become a pseudonym (measured: 800 KB of them take 10 to 30 million
  # reductions and 0.6 seconds). A page of 1,000 rows of 7 fields takes about 40 ms.
  @reductions 200_000_000
  @milliseconds 5_000
  # Measured, a page of 1 MiB takes 10 to 60 MiB, and up to 80 when it holds little but lists of
  # identifiers of 5 bytes. A text of 2 MiB of tiny lists or objects takes up to 220 MiB.
  @heap_mebibytes 96
  @word 8
  @tick 10

  @typedoc """
  The limits of the work on one answer: `reductions:`, `milliseconds:`, and `heap_words:`, the
  words of memory, the binaries it refers to and the garbage collection counted.
  """
  @type limits :: [
          reductions: pos_integer(),
          milliseconds: pos_integer(),
          heap_words: pos_integer()
        ]

  @doc """
  The limits of the role: #{@reductions} reductions, #{@milliseconds} ms and #{@heap_mebibytes} MiB.
  """
  @spec limits() :: limits()
  def limits,
    do: [
      reductions: @reductions,
      milliseconds: @milliseconds,
      heap_words: div(@heap_mebibytes * 1_048_576, @word)
    ]

  @doc """
  What `work` answers, or that it was killed past `limits`: `:too_long` for its reductions or its
  milliseconds, `:too_much_memory`. When it raises, the caller exits with its reason.
  """
  @spec run((-> result), limits()) :: result | {:error, :too_long | :too_much_memory}
        when result: term()
  def run(work, limits) do
    caller = self()
    tag = make_ref()

    # The bound is set at the start of the process, before it reads anything.
    heap = %{
      size: Keyword.fetch!(limits, :heap_words),
      include_shared_binaries: true,
      kill: true,
      error_logger: false
    }

    {pid, monitor} =
      :erlang.spawn_opt(fn -> send(caller, {tag, work.()}) end, [:monitor, max_heap_size: heap])

    awaited(%{
      pid: pid,
      monitor: monitor,
      tag: tag,
      reductions: Keyword.fetch!(limits, :reductions),
      deadline: System.monotonic_time(:millisecond) + Keyword.fetch!(limits, :milliseconds)
    })
  end

  defp awaited(%{tag: tag, monitor: monitor} = run) do
    receive do
      {^tag, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, _pid, :killed} ->
        {:error, :too_much_memory}

      {:DOWN, ^monitor, :process, _pid, reason} ->
        exit({reason, {__MODULE__, :run, 2}})
    after
      @tick -> if past?(run), do: stopped(run), else: awaited(run)
    end
  end

  defp past?(run) do
    System.monotonic_time(:millisecond) > run.deadline or
      used(Process.info(run.pid, :reductions)) > run.reductions
  end

  # A process that has ended has used nothing more: its message waits in the mailbox.
  defp used({:reductions, used}), do: used
  defp used(nil), do: 0

  defp stopped(%{tag: tag} = run) do
    Process.exit(run.pid, :kill)
    Process.demonitor(run.monitor, [:flush])

    # An answer sent as it was stopped is not left in the caller's mailbox.
    receive do
      {^tag, _late} -> {:error, :too_long}
    after
      0 -> {:error, :too_long}
    end
  end
end

defmodule Ehos.ModuleTimes do
  @moduledoc """
  An ExUnit formatter that prints, when a run ends, the test modules that took longest, with the
  time each took from its start to its end, `setup_all` and its `on_exit` included.

  CI's Cluster job adds it beside the usual formatter, so each run shows which cluster test modules
  its time goes to (D-183):

      mix test --only cluster --formatter ExUnit.CLIFormatter --formatter Ehos.ModuleTimes

  ExUnit's own `--slowest-modules` turns on `--trace`, which sets every test's timeout to
  `:infinity` and runs one module at a time: the cluster tests would then lose their timeouts and
  run longer than they do. This formatter changes nothing in how the tests run.

  An async module's time includes the time it waited for the modules that ran beside it.
  """

  use Boundary, top_level?: true, check: [out: false]
  use GenServer

  @count 25

  @doc false
  @impl true
  def init(_opts), do: {:ok, %{started: %{}, times: %{}}}

  @doc false
  @impl true
  def handle_cast({:module_started, %ExUnit.TestModule{name: name}}, state) do
    {:noreply, put_in(state.started[name], System.monotonic_time(:millisecond))}
  end

  def handle_cast({:module_finished, %ExUnit.TestModule{name: name}}, state) do
    {started, still_started} = Map.pop(state.started, name)
    took = System.monotonic_time(:millisecond) - started
    {:noreply, %{state | started: still_started, times: Map.put(state.times, name, took)}}
  end

  def handle_cast({:suite_finished, _times}, state) do
    IO.write(report(state.times, @count))
    {:noreply, state}
  end

  def handle_cast(_event, state), do: {:noreply, state}

  @doc """
  The report of the `count` modules that took longest, from a map of each module to its time in
  milliseconds: the longest first, each line its time in seconds and its name.
  """
  @spec report(%{module() => non_neg_integer()}, pos_integer()) :: String.t()
  def report(times, _count) when map_size(times) == 0, do: ""

  def report(times, count) do
    lines =
      times
      |> Enum.sort_by(fn {name, took} -> {-took, inspect(name)} end)
      |> Enum.take(count)
      |> Enum.map(fn {name, took} -> line(name, took) end)

    ["\nThe #{length(lines)} slowest modules, from start to end:\n" | lines]
    |> Enum.join()
  end

  defp line(name, took) do
    seconds = :erlang.float_to_binary(took / 1000, decimals: 1)
    "#{String.pad_leading(seconds, 8)} s  #{inspect(name)}\n"
  end
end

defmodule Ehos.ModuleTimesTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  test "the report lists the slowest modules first, as many as asked" do
    times = %{Ehos.A => 1_500, Ehos.B => 300_250, Ehos.C => 42_000}

    assert Ehos.ModuleTimes.report(times, 2) ==
             "\nThe 2 slowest modules, from start to end:\n" <>
               "   300.3 s  Ehos.B\n" <>
               "    42.0 s  Ehos.C\n"
  end

  test "modules of the same time are listed by name" do
    times = %{Ehos.B => 1_000, Ehos.A => 1_000}

    assert Ehos.ModuleTimes.report(times, 5) ==
             "\nThe 2 slowest modules, from start to end:\n" <>
               "     1.0 s  Ehos.A\n" <>
               "     1.0 s  Ehos.B\n"
  end

  test "a run with no module prints nothing" do
    assert Ehos.ModuleTimes.report(%{}, 25) == ""
  end

  test "as a formatter, it prints each module that ran when the run ends" do
    ran = %ExUnit.TestModule{name: Ehos.Ran, tests: [%ExUnit.Test{state: nil}]}

    output =
      formatted([
        {:module_started, ran},
        {:test_finished, %ExUnit.Test{}},
        {:module_finished, ran}
      ])

    assert output =~ ~r/\A\nThe 1 slowest modules, from start to end:\n +\d+\.\d s  Ehos\.Ran\n\z/
  end

  test "a module whose tests were all excluded or skipped is left out" do
    excluded = %ExUnit.TestModule{
      name: Ehos.Excluded,
      tests: [%ExUnit.Test{state: {:excluded, "due to cluster filter"}}]
    }

    skipped = %ExUnit.TestModule{
      name: Ehos.Skipped,
      tests: [%ExUnit.Test{state: {:skipped, "due to skip tag"}}]
    }

    events =
      for module <- [excluded, skipped],
          event <- [:module_started, :module_finished],
          do: {event, module}

    assert formatted(events) == ""
  end

  test "a parameterized module's runs, which share its name, add up" do
    runs =
      for parameters <- [%{shard: 1}, %{shard: 2}] do
        %ExUnit.TestModule{
          name: Ehos.Parameterized,
          parameters: parameters,
          tests: [%ExUnit.Test{state: nil}]
        }
      end

    output =
      formatted(Enum.map(runs, &{:module_started, &1}) ++ Enum.map(runs, &{:module_finished, &1}))

    assert output =~
             ~r/\A\nThe 1 slowest modules, from start to end:\n +\d+\.\d s  Ehos\.Parameterized\n\z/
  end

  defp formatted(events) do
    {:ok, formatter} = GenServer.start_link(Ehos.ModuleTimes, [])
    on_exit(fn -> if Process.alive?(formatter), do: GenServer.stop(formatter) end)
    Enum.each(events, &GenServer.cast(formatter, &1))

    capture_io(fn ->
      Process.group_leader(formatter, Process.group_leader())
      GenServer.cast(formatter, {:suite_finished, %{run: 0, async: 0, load: nil}})
      :sys.get_state(formatter)
    end)
  end
end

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

  test "as a formatter, it prints each finished module when the run ends" do
    {:ok, formatter} = GenServer.start_link(Ehos.ModuleTimes, [])
    on_exit(fn -> if Process.alive?(formatter), do: GenServer.stop(formatter) end)
    module = %ExUnit.TestModule{name: Ehos.Finished}

    GenServer.cast(formatter, {:module_started, module})
    GenServer.cast(formatter, {:module_finished, module})
    GenServer.cast(formatter, {:test_finished, %ExUnit.Test{}})
    {:group_leader, leader} = Process.info(self(), :group_leader)

    output =
      capture_io(fn ->
        Process.group_leader(formatter, Process.group_leader())
        GenServer.cast(formatter, {:suite_finished, %{run: 0, async: 0, load: nil}})
        :sys.get_state(formatter)
      end)

    Process.group_leader(formatter, leader)

    assert output =~
             ~r/\A\nThe 1 slowest modules, from start to end:\n +\d+\.\d s  Ehos\.Finished\n\z/
  end
end

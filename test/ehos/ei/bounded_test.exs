defmodule Ehos.Ei.BoundedTest do
  # Work past each of its limits is killed, and the caller, which stands for a request, goes on.
  use ExUnit.Case, async: true

  alias Ehos.Ei.Bounded

  test "answers what the work answers" do
    assert Bounded.run(fn -> {:ok, "a page"} end, Bounded.limits()) == {:ok, "a page"}
  end

  test "kills work past its milliseconds, and leaves nothing in the caller's mailbox" do
    test = self()

    work = fn ->
      send(test, {:working, self()})
      Process.sleep(:infinity)
    end

    assert Bounded.run(work, limits(milliseconds: 20)) == {:error, :too_long}
    assert_received {:working, worker}
    assert stopped?(worker)
    refute_received _message
  end

  test "kills work past its reductions, well before its milliseconds" do
    limits = limits(reductions: 10_000, milliseconds: 10_000)
    {time, result} = :timer.tc(fn -> Bounded.run(&forever/0, limits) end)

    assert result == {:error, :too_long}
    assert time < 5_000_000
  end

  test "kills work past its memory, of terms and of binaries alike" do
    mebibytes = fn count -> div(count * 1_048_576, 8) end
    terms = fn -> 1..1_000_000 |> Enum.to_list() |> length() end
    binaries = fn -> 1..64 |> Enum.map(&:binary.copy(<<&1>>, 1_048_576)) |> collected() end

    for work <- [terms, binaries] do
      assert Bounded.run(work, limits(heap_words: mebibytes.(4))) == {:error, :too_much_memory}
      assert is_integer(Bounded.run(work, limits(heap_words: mebibytes.(256))))
    end

    refute_received _message
  end

  test "exits as work that raises does" do
    ExUnit.CaptureLog.capture_log(fn ->
      assert {{%RuntimeError{message: "no such page"}, _stack}, {Bounded, :run, 2}} =
               catch_exit(Bounded.run(fn -> raise "no such page" end, Bounded.limits()))
    end)
  end

  defp limits(limits), do: Keyword.merge(Bounded.limits(), limits)

  defp forever, do: forever()

  # The memory of a process is compared with its bound when it is collected.
  defp collected(held) do
    :erlang.garbage_collect()
    length(held)
  end

  defp stopped?(pid) do
    monitor = Process.monitor(pid)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}
    true
  end
end

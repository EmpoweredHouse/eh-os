defmodule Ehos.Mcp.ChecksTest do
  use ExUnit.Case, async: true

  alias Ehos.Mcp.Checks

  @refused {:error,
            "2 of your calls are being checked against their capabilities' schemas already. " <>
              "Try again once one of them has an answer."}

  setup do
    registry = :"checks_#{System.unique_integer([:positive])}"
    start_supervised!(Checks.child_spec(registry))
    %{registry: registry}
  end

  test "runs a check and answers what it answers", %{registry: registry} do
    assert Checks.run(registry, "person-1", fn -> {:ok, :checked} end) == {:ok, :checked}
    assert Registry.lookup(registry, "person-1") == []
  end

  test "refuses a person's third check while two run, and runs it once one ends", %{
    registry: registry
  } do
    first = holding(registry, "person-1")
    _second = holding(registry, "person-1")

    assert Checks.run(registry, "person-1", fn -> flunk("ran past the bound") end) == @refused
    assert Checks.run(registry, "person-2", fn -> :other end) == :other

    release(first)

    assert Checks.run(registry, "person-1", fn -> :third end) == :third
  end

  test "no longer counts the check of a process that was killed", %{registry: registry} do
    first = holding(registry, "person-1")
    _second = holding(registry, "person-1")

    ref = Process.monitor(first)
    Process.exit(first, :kill)
    assert_receive {:DOWN, ^ref, :process, ^first, :killed}
    wait_until(fn -> length(Registry.lookup(registry, "person-1")) == 1 end)

    assert Checks.run(registry, "person-1", fn -> :after end) == :after
  end

  test "no longer counts a check that raised", %{registry: registry} do
    assert_raise RuntimeError, fn ->
      Checks.run(registry, "person-1", fn -> raise "broken" end)
    end

    assert Registry.lookup(registry, "person-1") == []
  end

  # A check of `person` that runs until it is released, once it is counted.
  defp holding(registry, person) do
    test = self()

    pid =
      spawn(fn ->
        Checks.run(registry, person, fn ->
          send(test, {:running, self()})

          receive do
            :release -> :ok
          end
        end)

        send(test, {:released, self()})
      end)

    assert_receive {:running, ^pid}
    pid
  end

  defp release(pid) do
    send(pid, :release)
    assert_receive {:released, ^pid}
  end

  # The registry drops a dead process's entries when it reads its exit, not necessarily before
  # the monitor's message reaches the test.
  defp wait_until(done?, tries \\ 100), do: waited(done?.(), done?, tries)

  defp waited(true, _done?, _tries), do: :ok
  defp waited(false, _done?, 0), do: flunk("the registry kept the killed process's check")

  defp waited(false, done?, tries) do
    Process.sleep(1)
    wait_until(done?, tries - 1)
  end
end

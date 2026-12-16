defmodule Ehos.ClockTest do
  # #2607: a call's answer is dated by the monotonic clock, so a slow license server does not narrow
  # the 60 seconds a license's iat may be ahead of the installation.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.{Clock, ClockMock}

  setup :verify_on_exit!

  test "a call made at a time answers its result and that time with the whole seconds it took" do
    {:ok, ticks} = Agent.start_link(fn -> [0, 9_400] end)

    stub(ClockMock, :monotonic_ms, fn ->
      Agent.get_and_update(ticks, fn [t | rest] -> {t, rest} end)
    end)

    assert Clock.timed(1_000, fn -> :answer end) == {:answer, 1_009}
  end
end

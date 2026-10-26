defmodule Ehos.Audit.RecordableTest do
  # D-145: every bounded refusal (a workload's, a presented credential's, a pipeline's, a person's
  # without the console, a workload's refused read or mail) asks `Audit.recordable?/1`, which takes
  # the limit and the window `:ehos, :rate_limits, :refusals` sets. Not async: it sets them.
  use ExUnit.Case, async: false

  alias Ehos.Audit

  setup do
    limits = Application.get_env(:ehos, :rate_limits, %{})
    Application.put_env(:ehos, :rate_limits, %{refusals: %{limit: 1, window_ms: 300}})
    on_exit(fn -> Application.put_env(:ehos, :rate_limits, limits) end)
  end

  test "takes the configured limit and window, for each key" do
    key = "api_refused:identity:#{Ecto.UUID.generate()}"
    other = "api_refused:credential:#{Ecto.UUID.generate()}"

    assert Audit.recordable?([key])
    refute Audit.recordable?([key])
    assert Audit.recordable?([other])

    Process.sleep(400)
    assert Audit.recordable?([key])
  end

  test "is a row only while every key allows it, and counts no key after the first past it" do
    Application.put_env(:ehos, :rate_limits, %{refusals: %{limit: 2, window_ms: 60_000}})
    credential = "api_refused:credential:#{Ecto.UUID.generate()}"
    workload = "api_refused:workload:#{Ecto.UUID.generate()}"

    assert Audit.recordable?([credential, workload])
    assert Audit.recordable?([credential])
    refute Audit.recordable?([credential, workload])

    # The workload's key was counted once: not for the refusal its credential's key was past.
    assert Audit.recordable?([workload])
    refute Audit.recordable?([workload])
  end
end

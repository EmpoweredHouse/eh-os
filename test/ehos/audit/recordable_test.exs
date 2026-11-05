defmodule Ehos.Audit.RecordableTest do
  # D-145: every bounded refusal (a workload's, a presented credential's, a pipeline's, a person's
  # without the console, a workload's refused read or mail) asks `Audit.recordable?/1`, which is a
  # row while each key is within 60 refusals a minute.
  use ExUnit.Case, async: true

  import Ehos.RateLimits
  import Hammox

  alias Ehos.Audit

  setup :verify_on_exit!

  test "is a row while its key is within 60 refusals a minute" do
    key = "api_refused:identity:#{Ecto.UUID.generate()}"
    stub_hits()

    assert Audit.recordable?([key])
    assert_received {:hit, ^key, 60_000, 60, 1}
  end

  test "is no row once its key is past its bound" do
    key = "api_refused:identity:#{Ecto.UUID.generate()}"
    stub_hits(%{key => {:deny, 30_000}})

    refute Audit.recordable?([key])
  end

  test "is a row only while every key allows it, and counts no key after the first past it" do
    credential = "api_refused:credential:#{Ecto.UUID.generate()}"
    workload = "api_refused:workload:#{Ecto.UUID.generate()}"
    stub_hits()

    assert Audit.recordable?([credential, workload])
    assert_received {:hit, ^credential, 60_000, 60, 1}
    assert_received {:hit, ^workload, 60_000, 60, 1}

    stub_hits(%{credential => {:deny, 30_000}})
    refute Audit.recordable?([credential, workload])
    refute_received {:hit, ^workload, _window_ms, _limit, _increment}
  end
end

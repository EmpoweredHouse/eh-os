defmodule Ehos.Audit.RecordableTest do
  # D-145: every bounded refusal (a workload's, a presented credential's, a pipeline's, a person's
  # without the console, a workload's refused read or mail) asks `Audit.recordable?/1`, which is a
  # row while each key is within 60 refusals a minute.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Audit

  setup :verify_on_exit!

  test "is a row while its key is within 60 refusals a minute" do
    key = "api_refused:identity:#{Ecto.UUID.generate()}"
    mock_hit(key, {:allow, 60})

    assert Audit.recordable?([key])
  end

  test "is no row once its key is past its bound" do
    key = "api_refused:identity:#{Ecto.UUID.generate()}"
    mock_hit(key, {:deny, 30_000})

    refute Audit.recordable?([key])
  end

  test "is a row only while every key allows it, and counts no key after the first past it" do
    credential = "api_refused:credential:#{Ecto.UUID.generate()}"
    workload = "api_refused:workload:#{Ecto.UUID.generate()}"
    mock_hit(credential, {:allow, 1})
    mock_hit(workload, {:allow, 1})

    assert Audit.recordable?([credential, workload])

    # The workload's key is not counted for the refusal its credential's key was past: a call to
    # the limiter with it would find no expectation.
    mock_hit(credential, {:deny, 30_000})
    refute Audit.recordable?([credential, workload])
  end

  defp mock_hit(key, answer),
    do: expect(Ehos.RateLimitMock, :hit, fn ^key, 60_000, 60, 1 -> answer end)
end

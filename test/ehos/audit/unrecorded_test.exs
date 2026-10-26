defmodule Ehos.Audit.UnrecordedTest do
  # D-145, #1000: the refusals past the audit record's bound are counted into EHOS's own logs once a
  # minute, one line a key, at most 100 keys and the rest in one more, and never into the record.
  use Ehos.DataCase, async: true

  import ExUnit.CaptureLog

  alias Ehos.Audit
  alias Ehos.Audit.Unrecorded

  test "logs each key with its count, the most refused first" do
    log = capture_log(fn -> Unrecorded.log(%{"a:1" => 3, "b:2" => 70}) end)

    assert [first, second] =
             log |> String.split("\n") |> Enum.filter(&(&1 =~ "past the audit record's bound"))

    assert first =~ "70 refusals of b:2"
    assert second =~ "3 refusals of a:1"
  end

  test "logs at most 100 keys, and the rest summed in one more line" do
    counts = Map.new(1..103, &{"key:#{&1}", &1})
    log = capture_log(fn -> Unrecorded.log(counts) end)
    lines = log |> String.split("\n") |> Enum.filter(&(&1 =~ "past the audit record's bound"))

    assert length(lines) == 101
    assert List.last(lines) =~ "6 refusals of 3 more keys"
  end

  test "logs nothing for nothing counted" do
    refute capture_log(fn -> Unrecorded.log(%{}) end) =~ "past the audit record's bound"
  end

  test "a refusal past the bound is not recordable, and is emitted with its key" do
    key = "api_refused:credential:#{Ecto.UUID.generate()}"
    test = self()
    handler = "unrecorded-#{key}"

    :ok =
      :telemetry.attach(
        handler,
        Unrecorded.event(),
        fn _event, %{count: 1}, %{key: emitted}, _config ->
          send(test, {:unrecorded, emitted})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    assert Enum.all?(1..60, fn _ -> Audit.recordable?([key]) end)
    refute_received {:unrecorded, ^key}

    refute Audit.recordable?([key])
    assert_received {:unrecorded, ^key}
  end

  # The node's own counter, which the tests never flush on a timer (config/test.exs).
  test "counts each refusal by its key and logs the count once it is flushed" do
    key = "mail_refused:not_agreed:workload:#{Ecto.UUID.generate()}"
    for _ <- 1..3, do: :ok = Unrecorded.count(key)

    log = capture_log(fn -> Unrecorded.flush() end)
    assert log =~ "3 refusals of #{key} past the audit record's bound"
    refute capture_log(fn -> Unrecorded.flush() end) =~ key
  end
end

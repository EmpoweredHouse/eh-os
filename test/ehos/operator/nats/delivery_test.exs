defmodule Ehos.Operator.Nats.DeliveryTest do
  # D-206 (#2107): how each durable consumer takes its messages, from what NATS said of it and of
  # its stream, and from what the status recorded on the pass before. That NATS answers what these
  # read is CI's Cluster job's (test/cluster/nats_streams_test.exs).
  use ExUnit.Case, async: true

  alias Ehos.Operator.Nats.Delivery

  @moduletag evidence: "D-206"

  @now ~U[2026-12-04 12:00:00Z]
  @week 604_800
  @invoices "billing.invoice_issued.v1"
  @name "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices"

  test "a consumer that has taken every message has no problem, and no time kept" do
    assert Delivery.records([facts()], [], @now) == [
             %{
               "consumer" => @name,
               "application" => "office",
               "event" => @invoices,
               "engineConsumer" => "office.ledger:inbox:invoices",
               "waiting" => 0,
               "unacknowledged" => 0,
               "redelivered" => 0,
               "ackFloor" => 7,
               "floor" => 9,
               "problems" => []
             }
           ]
  end

  test "messages that wait keep the time the floor was first seen where it is" do
    waiting = facts(%{"num_pending" => 2, "num_ack_pending" => 1, "num_redelivered" => 1})

    assert [first] = Delivery.records([waiting], [], @now)
    assert {first["since"], first["problems"]} == {"2026-12-04T12:00:00Z", []}

    later = DateTime.add(@now, 4 * 60)
    assert [still] = Delivery.records([waiting], [first], later)
    assert {still["since"], still["problems"]} == {"2026-12-04T12:00:00Z", []}

    after_five = DateTime.add(@now, 5 * 60)
    assert [stuck] = Delivery.records([waiting], [still], after_five)
    assert {stuck["since"], stuck["problems"]} == {"2026-12-04T12:00:00Z", ["stuck"]}
  end

  test "an acknowledgement that moves the floor starts the time again" do
    before = record(%{"since" => "2026-12-04T11:00:00Z", "ackFloor" => 6, "waiting" => 3})
    moved = facts(%{"num_pending" => 3})

    assert [record] = Delivery.records([moved], [before], @now)
    assert {record["since"], record["problems"]} == {"2026-12-04T12:00:00Z", []}
  end

  test "a consumer with as many messages unacknowledged as it hands out is blocked" do
    full = facts(%{"num_ack_pending" => 1_000, "config" => %{"max_ack_pending" => 1_000}})

    assert [%{"problems" => ["blocked"]}] = Delivery.records([full], [], @now)
  end

  test "a message that waited for most of the stream's maximum age is at risk" do
    before = record(%{"since" => at(-trunc(0.8 * @week)), "waiting" => 1})

    assert [%{"problems" => ["atRisk", "stuck"]}] =
             Delivery.records([facts(%{"num_pending" => 1})], [before], @now)
  end

  test "a consumer whose every message of its event waits, in a stream near its size, is at risk" do
    near_full = facts(%{"num_pending" => 4}, %{"bytes" => 820, "subjects" => %{@invoices => 4}})

    assert [%{"problems" => ["atRisk"]}] = Delivery.records([near_full], [], @now)

    acknowledged_some =
      facts(%{"num_pending" => 3}, %{"bytes" => 820, "subjects" => %{@invoices => 4}})

    assert [%{"problems" => []}] = Delivery.records([acknowledged_some], [], @now)
  end

  test "a message that waited past the stream's maximum age was missed, and stays so a week" do
    before = record(%{"since" => at(-@week - 30), "waiting" => 1})

    assert [missed] = Delivery.records([facts(%{"num_pending" => 1})], [before], @now)

    assert {missed["missedAt"], missed["problems"]} ==
             {"2026-12-04T12:00:00Z", ~w(missed atRisk stuck)}

    taken = facts()
    assert [kept] = Delivery.records([taken], [missed], DateTime.add(@now, @week - 1))
    assert {kept["missedAt"], kept["problems"]} == {"2026-12-04T12:00:00Z", ["missed"]}

    assert [gone] = Delivery.records([taken], [kept], DateTime.add(@now, @week))
    assert {gone["missedAt"], gone["problems"]} == {nil, []}
  end

  test "a miss found again keeps when it was first found" do
    before = record(%{"since" => at(-@week - 60), "waiting" => 1, "missedAt" => at(-30)})

    assert [%{"missedAt" => "2026-12-04T11:59:30Z", "problems" => ["missed" | _]}] =
             Delivery.records([facts(%{"num_pending" => 1})], [before], @now)
  end

  test "reads what NATS does not count as nothing" do
    odd = facts(%{"num_pending" => "3", "num_ack_pending" => nil, "config" => %{}})

    assert [%{"waiting" => 0, "unacknowledged" => 0, "problems" => []}] =
             Delivery.records([odd], [], @now)
  end

  test "starts the time again from a time it cannot read, and keeps no miss it cannot read" do
    before = record(%{"since" => "yesterday", "waiting" => 1, "missedAt" => "earlier"})

    assert [%{"since" => "2026-12-04T12:00:00Z", "problems" => []} = again] =
             Delivery.records([facts(%{"num_pending" => 1})], [before], @now)

    refute Map.has_key?(again, "missedAt")
  end

  test "a stream with no limits puts no message at risk, and drops none for its age" do
    unlimited = put_in(facts(%{"num_pending" => 4}).stream_info["config"], %{})
    before = record(%{"since" => at(-2 * @week), "waiting" => 4})

    assert [%{"problems" => ["stuck"]}] = Delivery.records([unlimited], [before], @now)
  end

  test "a message delivered and not acknowledged that the stream dropped was missed" do
    before = record(%{"unacknowledged" => 1, "floor" => 4})

    assert [%{"problems" => ["missed"], "missedAt" => "2026-12-04T12:00:00Z"}] =
             Delivery.records([facts(%{}, %{"first_seq" => 6})], [before], @now)

    # Still held, and acknowledged: the floor moved.
    acknowledged = %{"ack_floor" => %{"consumer_seq" => 8, "stream_seq" => 5}}

    assert [%{"problems" => []}] =
             Delivery.records([facts(acknowledged, %{"first_seq" => 5})], [before], @now)
  end

  test "messages that waited and are gone with nothing acknowledged were missed" do
    before = record(%{"since" => at(-60), "waiting" => 2})

    assert [%{"problems" => ["missed"], "missedAt" => "2026-12-04T12:00:00Z"}] =
             Delivery.records([facts()], [before], @now)

    # Taken: the acknowledgement floor moved.
    taken = facts(%{"ack_floor" => %{"consumer_seq" => 9, "stream_seq" => 11}})
    assert [%{"problems" => []}] = Delivery.records([taken], [before], @now)
  end

  test "names the problems a consumer gained since the pass before" do
    before = [record(%{"problems" => ["stuck"]})]
    now = [record(%{"problems" => ["atRisk", "stuck"]})]

    assert Delivery.new_problems(now, before) == [{hd(now), "atRisk"}]
    assert Delivery.new_problems(before, before) == []
  end

  defp at(seconds), do: @now |> DateTime.add(seconds) |> DateTime.to_iso8601()

  defp facts(consumer \\ %{}, state \\ %{}) do
    %{
      name: @name,
      application: "office",
      event: @invoices,
      engine_consumer: "office.ledger:inbox:invoices",
      stream: "billing",
      consumer:
        Map.merge(
          %{
            "num_pending" => 0,
            "num_ack_pending" => 0,
            "num_redelivered" => 0,
            "ack_floor" => %{"consumer_seq" => 7, "stream_seq" => 9}
          },
          consumer
        ),
      stream_info: %{
        "config" => %{"max_age" => @week * 1_000_000_000, "max_bytes" => 1_000},
        "state" =>
          Map.merge(
            %{"first_seq" => 1, "bytes" => 100, "subjects" => %{@invoices => 9}},
            state
          )
      }
    }
  end

  defp record(fields) do
    Map.merge(
      %{
        "consumer" => @name,
        "application" => "office",
        "event" => @invoices,
        "engineConsumer" => "office.ledger:inbox:invoices",
        "waiting" => 0,
        "unacknowledged" => 0,
        "redelivered" => 0,
        "ackFloor" => 7,
        "floor" => 9,
        "problems" => []
      },
      fields
    )
  end
end

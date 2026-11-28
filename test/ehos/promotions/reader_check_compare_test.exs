defmodule Ehos.Promotions.ReaderCheckCompareTest do
  # D-132's table: what a promotion of `sales` does to an application there that subscribes to its
  # names, from what `sales` publishes there now and what the candidate publishes.
  use ExUnit.Case, async: true

  alias Ehos.Promotions.ReaderCheck

  @moduletag evidence: "FM-27"

  @office %{id: "office-id", name: "office"}
  @audit %{id: "audit-id", name: "audit"}

  defp facts(now, candidate, others, candidate_subscribed \\ [], granted \\ []) do
    %{
      application: "sales",
      now: set(now),
      candidate: set(candidate),
      candidate_subscribed: MapSet.new(candidate_subscribed),
      others: others,
      granted: granted
    }
  end

  defp granted(application, subscribed),
    do: %{application: application, subscribed: MapSet.new(subscribed)}

  defp set(:unknown), do: :unknown
  defp set(names), do: MapSet.new(names)

  defp reader(application, subscribed, opts \\ []) do
    %{
      application: application,
      subscribed: MapSet.new(subscribed),
      published: MapSet.new(Keyword.get(opts, :published, [])),
      unchecked: Keyword.get(opts, :unchecked, false)
    }
  end

  test "a name a reader subscribes to, published now and not by the candidate, is broken" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1"], ["sales.placed.v2"], [reader(@office, ["sales.placed.v1"])])
      )

    assert outcome.broken == [%{name: "sales.placed.v1", reader: @office}]
    assert outcome.cannot_tell == [] and outcome.reader_first == []
  end

  # D-41: a reader whose version in force subscribes to the name, with no document of its own.
  test "a name a reader is granted, published now and not by the candidate, is broken" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1"], ["sales.placed.v2"], [], [], [
          granted(@office, ["sales.placed.v1"])
        ])
      )

    assert outcome == %{
             ReaderCheck.none()
             | broken: [%{name: "sales.placed.v1", reader: @office}]
           }
  end

  test "a reader only granted is told as any reader, and never as not checked" do
    granted = [
      granted(@office, ["sales.placed.v1", "sales.shipped.v1", "sales.billed.v1"])
    ]

    assert ReaderCheck.compare(
             facts(["sales.placed.v1", "sales.billed.v1"], ["sales.billed.v1"], [], [], granted)
           ) == %{
             ReaderCheck.none()
             | broken: [%{name: "sales.placed.v1", reader: @office}],
               reader_first: [%{name: "sales.shipped.v1", reader: @office}]
           }

    assert ReaderCheck.compare(facts(:unknown, ["sales.billed.v1"], [], [], granted)) == %{
             ReaderCheck.none()
             | cannot_tell: [
                 %{name: "sales.placed.v1", reader: @office},
                 %{name: "sales.shipped.v1", reader: @office}
               ]
           }
  end

  test "a reader found in its documents and in its version in force is said once" do
    outcome =
      ReaderCheck.compare(
        facts(
          ["sales.placed.v1"],
          ["sales.placed.v2"],
          [reader(@office, ["sales.placed.v1"])],
          [],
          [
            granted(@office, ["sales.placed.v1"])
          ]
        )
      )

    assert outcome == %{
             ReaderCheck.none()
             | broken: [%{name: "sales.placed.v1", reader: @office}]
           }
  end

  test "a candidate that publishes both versions breaks nothing" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1"], ["sales.placed.v1", "sales.placed.v2"], [
          reader(@office, ["sales.placed.v1"])
        ])
      )

    assert outcome == ReaderCheck.none()
  end

  test "a candidate that declares nothing EHOS read breaks every name published now and read" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1", "sales.paid.v1"], :unknown, [
          reader(@office, ["sales.placed.v1"]),
          reader(@audit, ["sales.paid.v1", "sales.placed.v1"])
        ])
      )

    assert outcome.broken == [
             %{name: "sales.paid.v1", reader: @audit},
             %{name: "sales.placed.v1", reader: @audit},
             %{name: "sales.placed.v1", reader: @office}
           ]
  end

  test "when what sales publishes now cannot be told, a name the candidate drops is said" do
    outcome =
      ReaderCheck.compare(
        facts(:unknown, ["sales.placed.v2"], [reader(@office, ["sales.placed.v1"])])
      )

    assert outcome.broken == []
    assert outcome.cannot_tell == [%{name: "sales.placed.v1", reader: @office}]

    assert ReaderCheck.compare(facts(:unknown, :unknown, [reader(@office, ["sales.placed.v1"])])).cannot_tell ==
             [%{name: "sales.placed.v1", reader: @office}]

    assert ReaderCheck.compare(
             facts(:unknown, ["sales.placed.v1"], [reader(@office, ["sales.placed.v1"])])
           ) ==
             ReaderCheck.none()
  end

  test "a reader that went first, of a name sales does not publish now, is said, not refused" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1"], ["sales.placed.v1"], [reader(@office, ["sales.invoiced.v1"])])
      )

    assert outcome.broken == []
    assert outcome.reader_first == [%{name: "sales.invoiced.v1", reader: @office}]

    # Nor when the candidate declares nothing: the promotion changes nothing of it.
    assert ReaderCheck.compare(
             facts(["sales.placed.v1"], :unknown, [reader(@office, ["sales.invoiced.v1"])])
           ).broken ==
             []
  end

  test "another publisher's names, and a name beginning with sales without its dot, are not read" do
    outcome =
      ReaderCheck.compare(
        facts(["sales.placed.v1"], [], [
          reader(@office, ["salesforce.placed.v1", "ledger.month.booked.v1"])
        ])
      )

    assert outcome == ReaderCheck.none()
  end

  test "the candidate's subscription to a name its publisher there does not publish is said" do
    ledger = %{id: "ledger-id", name: "ledger"}

    outcome =
      ReaderCheck.compare(
        facts(
          [],
          [],
          [reader(ledger, [], published: ["ledger.month.booked.v1"])],
          ["ledger.month.booked.v1", "ledger.month.closed.v1", "nowhere.thing.v1"]
        )
      )

    # A publisher with no deployment there is not said: nothing there to name.
    assert outcome.unpublished == [{"ledger.month.closed.v1", ledger}]
  end

  test "a publisher whose deployments declare nothing EHOS read is not checked, and named so" do
    ledger = %{id: "ledger-id", name: "ledger"}

    outcome =
      ReaderCheck.compare(
        facts([], [], [reader(ledger, [], unchecked: true)], ["ledger.month.closed.v1"])
      )

    assert outcome.unpublished == []
    assert outcome.unchecked == [ledger]
  end
end

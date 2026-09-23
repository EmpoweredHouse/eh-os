defmodule Ehos.Operator.ConditionTest do
  use ExUnit.Case, async: true

  alias Ehos.Operator.Condition

  doctest Condition

  @earlier "2026-09-23T10:00:00Z"
  @later "2026-09-23T11:00:00Z"

  defp ready(status, reason),
    do: %{"type" => "Ready", "status" => status, "reason" => reason}

  test "keeps the transition time when the status has not changed" do
    [first] = Condition.put([], ready("False", "Waiting"), @earlier)
    [second] = Condition.put([first], ready("False", "StillWaiting"), @later)

    assert second["lastTransitionTime"] == @earlier
    assert second["reason"] == "StillWaiting"
  end

  test "records a new transition time when the status changes" do
    [first] = Condition.put([], ready("False", "Waiting"), @earlier)
    [second] = Condition.put([first], ready("True", "Ready"), @later)

    assert second["lastTransitionTime"] == @later
  end

  test "leaves conditions of other types alone" do
    synced = %{
      "type" => "Synced",
      "status" => "True",
      "reason" => "Done",
      "lastTransitionTime" => @earlier
    }

    conditions = Condition.put([synced], ready("False", "Waiting"), @later)

    assert Enum.map(conditions, & &1["type"]) == ["Synced", "Ready"]
    assert hd(conditions) == synced
  end

  test "updates a condition where it stands, so an unchanged status stays unchanged" do
    synced = %{
      "type" => "Synced",
      "status" => "True",
      "reason" => "Done",
      "lastTransitionTime" => @earlier
    }

    conditions = Condition.put([synced], ready("False", "Waiting"), @earlier)

    assert Condition.put(conditions, ready("False", "Waiting"), @later) == conditions

    assert conditions |> Condition.put(synced, @later) |> Enum.map(& &1["type"]) == [
             "Synced",
             "Ready"
           ]
  end
end

defmodule Ehos.Operator.Nats.FloorsTest do
  use ExUnit.Case, async: true

  alias Ehos.Operator.Nats.Floors

  setup do
    term = :"floors_term_#{System.unique_integer([:positive])}"
    %{term: term, floors: start_supervised!({Floors, name: nil, term: term})}
  end

  test "remembers the floors of each environment, and forgets those that are none", c do
    :ok = Floors.put(c.floors, "uid-1", %{"ledger" => 7})
    :ok = Floors.put(c.floors, "uid-2", %{"books" => 3})
    assert Floors.read(c.floors, "uid-1") == %{"ledger" => 7}

    :ok = Floors.put(c.floors, "uid-1", %{})
    assert Floors.read(c.floors, "uid-1") == %{}
    assert :sys.get_state(c.floors).floors == %{"uid-2" => %{"books" => 3}}
  end

  # Another replica may have made consumers again while this one did not lead.
  test "forgets every floor when the replica leads again", c do
    leader = start_supervised!({Agent, fn -> nil end}, id: :first)
    Process.register(leader, c.term)
    :ok = Floors.put(c.floors, "uid-1", %{"ledger" => 7})
    assert Floors.read(c.floors, "uid-1") == %{"ledger" => 7}

    stop_supervised!(:first)
    again = start_supervised!({Agent, fn -> nil end}, id: :again)
    Process.register(again, c.term)

    assert Floors.read(c.floors, "uid-1") == %{}
  end

  test "remembers nothing without the process" do
    assert Floors.put(nil, "uid-1", %{"ledger" => 7}) == :ok
    assert Floors.read(nil, "uid-1") == %{}
    assert Floors.read(:not_started, "uid-1") == %{}
  end
end

defmodule Ehos.Licensing.EnterpriseRequestTest do
  # D-251, D-254: the state of an Enterprise request is read within the protocol's bounds, with
  # whether the terms are agreed and its deadlines optional, and an issuer's reason never reaches
  # a terminal as it is.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.EnterpriseRequest

  @moduletag evidence: "D-251"

  test "a state with a field the protocol does not name is read without it" do
    object = %{
      "id" => "r-1",
      "state" => "waiting",
      "asked_at" => 0,
      "decide_by" => 253_402_300_799,
      "priority" => "high"
    }

    assert EnterpriseRequest.state(object) ==
             {:ok,
              %{
                id: "r-1",
                state: :waiting,
                asked_at: 0,
                terms_agreed: false,
                decide_by: 253_402_300_799,
                license_by: nil,
                license: nil,
                reason: nil
              }}
  end

  test "terms_agreed is read as sent, and as agreed when a state without it has license_by" do
    base = %{"id" => "r-1", "state" => "accepted", "asked_at" => 0, "decide_by" => 10}

    for {object, agreed} <- [
          {Map.put(base, "terms_agreed", true), true},
          {Map.put(base, "terms_agreed", false), false},
          {Map.merge(base, %{"terms_agreed" => false, "license_by" => 20}), false},
          {Map.put(base, "license_by", 20), true},
          {base, false}
        ] do
      assert {:ok, %{terms_agreed: ^agreed}} = EnterpriseRequest.state(object), inspect(object)
    end

    assert EnterpriseRequest.state(Map.put(base, "terms_agreed", "yes")) == :out_of_bounds
  end

  test "a state without decide_by or license_by is read, with no deadline" do
    object = %{
      "id" => "r-1",
      "state" => "licensed",
      "asked_at" => 0,
      "terms_agreed" => true,
      "license" => "l-1"
    }

    assert EnterpriseRequest.state(object) ==
             {:ok,
              %{
                id: "r-1",
                state: :licensed,
                asked_at: 0,
                terms_agreed: true,
                decide_by: nil,
                license_by: nil,
                license: "l-1",
                reason: nil
              }}
  end

  test "an issuer's reason shows each control or format character as its code point" do
    assert EnterpriseRequest.shown("Ask again.\n\e[31mPaid\u202E\u0007") ==
             "Ask again.<U+000A><U+001B>[31mPaid<U+202E><U+0007>"

    assert EnterpriseRequest.shown("Zażółć gęślą jaźń.") == "Zażółć gęślą jaźń."
  end
end

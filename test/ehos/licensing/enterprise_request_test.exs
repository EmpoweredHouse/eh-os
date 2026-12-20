defmodule Ehos.Licensing.EnterpriseRequestTest do
  # D-251: the state of an Enterprise request is read within the protocol's bounds, and an
  # issuer's reason never reaches a terminal as it is.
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
                decide_by: 253_402_300_799,
                license_by: nil,
                license: nil,
                reason: nil
              }}
  end

  test "an issuer's reason shows each control or format character as its code point" do
    assert EnterpriseRequest.shown("Ask again.\n\e[31mPaid\u202E\u0007") ==
             "Ask again.<U+000A><U+001B>[31mPaid<U+202E><U+0007>"

    assert EnterpriseRequest.shown("Zażółć gęślą jaźń.") == "Zażółć gęślą jaźń."
  end
end

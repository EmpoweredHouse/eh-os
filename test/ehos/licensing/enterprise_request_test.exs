defmodule Ehos.Licensing.EnterpriseRequestTest do
  # D-251: what an administrator asks for Enterprise with is held to the protocol's bounds before
  # the installation signs it, and an issuer's reason never reaches a terminal as it is.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.EnterpriseRequest

  @moduletag evidence: "D-251"

  test "an ask is trimmed, its country put in capital letters, and an empty contact left out" do
    params = %{"legal_name" => "  Example Company Ltd ", "country" => " pl", "contact" => " "}

    assert EnterpriseRequest.ask(params) ==
             {:ok, %{legal_name: "Example Company Ltd", country: "PL", contact: nil}}

    assert {:ok, ask} =
             EnterpriseRequest.ask(Map.put(params, "contact", "it@example.com"))

    assert ask.contact == "it@example.com"

    assert EnterpriseRequest.claims(ask) == %{
             "legal_name" => "Example Company Ltd",
             "country" => "PL",
             "contact" => "it@example.com"
           }

    assert EnterpriseRequest.claims(%{ask | contact: nil}) == %{
             "legal_name" => "Example Company Ltd",
             "country" => "PL"
           }
  end

  test "a legal name of 200 bytes and a contact of 254 are within the bounds" do
    contact = String.duplicate("a", 241) <> "@example.com"

    params = %{
      "legal_name" => String.duplicate("ą", 100),
      "country" => "DE",
      "contact" => contact
    }

    assert {:ok, %{contact: ^contact}} = EnterpriseRequest.ask(params)
  end

  test "an ask with a field out of its bounds is refused, naming the field" do
    valid = %{"legal_name" => "Example Company Ltd", "country" => "PL", "contact" => ""}

    for {changed, refusal} <- [
          {%{"legal_name" => ""}, :invalid_legal_name},
          {%{"legal_name" => "   "}, :invalid_legal_name},
          {%{"legal_name" => String.duplicate("a", 201)}, :invalid_legal_name},
          {%{"legal_name" => "Example\nCompany"}, :invalid_legal_name},
          {%{"legal_name" => "Example \u202ECompany"}, :invalid_legal_name},
          {%{"legal_name" => 42}, :invalid_legal_name},
          {%{"country" => "POL"}, :invalid_country},
          {%{"country" => "P1"}, :invalid_country},
          # Letters that only Unicode's case mapping makes two capitals.
          {%{"country" => "ß"}, :invalid_country},
          {%{"country" => "ﬀ"}, :invalid_country},
          {%{"country" => nil}, :invalid_country},
          # A contact given as something else than text is refused, not left out.
          {%{"contact" => 42}, :invalid_contact},
          {%{"contact" => ["a@b.example"]}, :invalid_contact},
          {%{"contact" => true}, :invalid_contact},
          {%{"contact" => "it"}, :invalid_contact},
          {%{"contact" => "it@@example.com"}, :invalid_contact},
          {%{"contact" => "i t@example.com"}, :invalid_contact},
          {%{"contact" => "zoë@example.com"}, :invalid_contact},
          {%{"contact" => String.duplicate("a", 243) <> "@example.com"}, :invalid_contact}
        ] do
      assert EnterpriseRequest.ask(Map.merge(valid, changed)) == {:error, refusal},
             inspect(changed)
    end

    assert EnterpriseRequest.ask(%{}) == {:error, :invalid_legal_name}
    assert EnterpriseRequest.ask("not a map") == {:error, :invalid_legal_name}
  end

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

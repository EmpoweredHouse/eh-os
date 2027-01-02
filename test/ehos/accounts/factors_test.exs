defmodule Ehos.Accounts.FactorsTest do
  use ExUnit.Case, async: true

  alias Ehos.Accounts.Factors

  @moduletag evidence: "D-257"

  test "a sign-in with a first factor alone gives one factor, kept and read back in claims" do
    factors = Factors.first_only(:password)

    assert Factors.count(factors) == 1

    assert Factors.to_claims(factors) == %{
             "first" => "password",
             "second" => nil,
             "second_at" => nil
           }

    assert factors |> Factors.to_claims() |> Factors.from_claims() == factors
  end

  test "a second factor gives two, with when it was given" do
    factors = %Factors{first: :password, second: :totp, second_at: ~U[2026-12-22 10:00:00Z]}

    assert Factors.count(factors) == 2
    assert factors |> Factors.to_claims() |> Factors.from_claims() == factors
  end

  test "claims without factors, or with what EHOS does not know, count as one factor" do
    for claims <- [
          nil,
          %{},
          %{"first" => "fingerprint", "second" => nil, "second_at" => nil},
          %{"first" => "password", "second" => "totp", "second_at" => nil},
          %{"first" => "password", "second" => nil, "second_at" => 1_766_400_000},
          %{"first" => "password", "second" => "totp", "second_at" => 10 ** 20}
        ] do
      assert Factors.from_claims(claims) == Factors.before_recorded()
    end

    assert Factors.count(Factors.before_recorded()) == 1
  end
end

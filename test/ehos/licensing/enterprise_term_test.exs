defmodule Ehos.Licensing.EnterpriseTermTest do
  # #2751: when Enterprise ends, from when a renewal opens, and which notice the console gives.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.{EnterpriseTerm, License}

  @moduletag evidence: "D-247"

  @day 86_400
  @now 1_800_000_000

  test "61 days before the end: no notice, and no renewal yet" do
    term = EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 61 * @day)], @now, nil)

    assert term == %{
             ends_at: @now + 61 * @day,
             ended: false,
             days_left: 61,
             renewal_from: @now + @day,
             renewal_open: false,
             notice: nil
           }
  end

  test "59 days before the end: the notice, and a renewal" do
    term = EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 59 * @day)], @now, nil)

    assert {term.days_left, term.renewal_open, term.notice} == {59, true, :ending}
  end

  test "13 days before the end, and an end within the day: the stronger notice" do
    assert %{days_left: 13, notice: :urgent} =
             EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 13 * @day)], @now, nil)

    assert %{days_left: 1, notice: :urgent} =
             EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 3600)], @now, nil)
  end

  test "a renewal held that starts when the license in force ends moves the end" do
    licenses = [
      ce(),
      ee(@now - 300 * @day, @now + 10 * @day),
      ee(@now + 10 * @day, @now + 375 * @day)
    ]

    assert %{ends_at: ends, notice: nil} = EnterpriseTerm.of(licenses, @now, nil)
    assert ends == @now + 375 * @day
  end

  test "a renewal that drops a feature of the license in force does not move the end" do
    licenses = [
      ce(),
      %{ee(@now - 300 * @day, @now + 10 * @day) | features: ["sso", "audit-export"]},
      %{ee(@now + 10 * @day, @now + 375 * @day) | features: ["sso"]}
    ]

    assert %{ends_at: ends} = EnterpriseTerm.of(licenses, @now, nil)
    assert ends == @now + 10 * @day
  end

  test "exactly 60 days before the end, the renewal opens; exactly 14, the notice is stronger" do
    assert %{days_left: 60, renewal_open: true, notice: :ending} =
             EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 60 * @day)], @now, nil)

    assert %{days_left: 14, notice: :urgent} =
             EnterpriseTerm.of([ce(), ee(@now - 30 * @day, @now + 14 * @day)], @now, nil)
  end

  test "a renewal that starts after a gap does not move the end" do
    licenses = [
      ce(),
      ee(@now - 300 * @day, @now + 10 * @day),
      ee(@now + 20 * @day, @now + 400 * @day)
    ]

    assert %{ends_at: ends, notice: :urgent} = EnterpriseTerm.of(licenses, @now, nil)
    assert ends == @now + 10 * @day
  end

  test "after the end, the lapsed notice with the day it ended" do
    assert EnterpriseTerm.of([ce()], @now, @now - 3 * @day) == %{
             ends_at: @now - 3 * @day,
             ended: true,
             days_left: 0,
             renewal_from: @now - 63 * @day,
             renewal_open: true,
             notice: :lapsed
           }
  end

  test "Community that never held Enterprise, and no license at all, have no term" do
    assert EnterpriseTerm.of([ce()], @now, nil) == nil
    assert EnterpriseTerm.of([], @now, nil) == nil
  end

  test "the thresholds" do
    assert {EnterpriseTerm.renewal_days(), EnterpriseTerm.urgent_days()} == {60, 14}
  end

  defp ce, do: license(:ce, @now - 400 * @day, nil)
  defp ee(nbf, exp), do: license(:ee, nbf, exp)

  defp license(edition, nbf, exp) do
    %License{
      jti: "license-#{System.unique_integer([:positive])}",
      edition: edition,
      org: "Kestrow",
      features: [],
      report: 7,
      iat: nbf,
      nbf: nbf,
      exp: exp,
      kid: "kid",
      token: "token"
    }
  end
end

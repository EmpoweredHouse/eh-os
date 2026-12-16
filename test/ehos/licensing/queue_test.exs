defmodule Ehos.Licensing.QueueTest do
  # D-212 (#2589): which license is in force at a time, and which the installation keeps, from the
  # licenses and the clock alone.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Licensing.{License, Queue}

  @moduletag evidence: "D-212"

  @now 1_800_000_000
  @day 86_400

  test "with no license the installation is unregistered and nothing is on" do
    assert Queue.in_force([], @now) == nil
    assert Queue.state([], @now, nil) == :unregistered
    refute Queue.enabled?([], "sso", @now)
  end

  test "a CE license is in force with no end, and turns no feature on" do
    ce = ce("ce", iat: @now)
    later = @now + 100 * 365 * @day

    assert Queue.in_force([ce], later) == ce
    assert Queue.state([ce], later, nil) == :ce
    refute Queue.enabled?([ce], "sso", later)
  end

  test "of two CE licenses, the one with the latest iat holds" do
    older = ce("older", iat: @now - @day)
    newer = ce("newer", iat: @now)

    assert Queue.in_force([newer, older], @now) == newer
    assert Queue.held([older, newer], @now) == [newer]
  end

  test "an EE license whose nbf is the current one's exp takes over at that moment with no call" do
    current = ee("current", iat: @now - @day, nbf: @now - @day, exp: @now + @day, features: ["a"])

    ahead =
      ee("ahead", iat: @now - @day, nbf: @now + @day, exp: @now + 30 * @day, features: ["b"])

    licenses = [ce("ce", iat: @now - 2 * @day), current, ahead]

    assert Queue.in_force(licenses, @now) == current
    assert Queue.enabled?(licenses, "a", @now + @day - 1)
    refute Queue.enabled?(licenses, "b", @now + @day - 1)
    assert Queue.in_force(licenses, @now + @day) == ahead
    assert Queue.enabled?(licenses, "b", @now + @day)
    refute Queue.enabled?(licenses, "a", @now + @day)
  end

  test "an EE license with a later iat whose nbf has passed takes over at once" do
    wide = ee("wide", iat: @now - 10, nbf: @now - 10, exp: @now + 30 * @day)
    narrow = ee("narrow", iat: @now, nbf: @now, exp: @now + 30 * @day, features: [])

    assert Queue.in_force([wide, narrow], @now) == narrow
    refute Queue.enabled?([wide, narrow], "sso", @now)
  end

  test "an EE license whose nbf is ahead turns nothing on" do
    ahead = ee("ahead", iat: @now, nbf: @now + @day, exp: @now + 30 * @day)

    assert Queue.in_force([ce("ce", iat: @now), ahead], @now).jti == "ce"
    refute Queue.enabled?([ahead], "sso", @now)
  end

  test "an older, wider EE license installed after a narrower one turns nothing on" do
    narrower = ee("narrower", iat: @now, nbf: @now, exp: @now + 30 * @day, features: [])
    wider = ee("wider", iat: @now - @day, nbf: @now - @day, exp: @now + 60 * @day)

    refute Queue.enabled?([narrower, wider], "sso", @now)
  end

  test "of two EE licenses issued at once, the one whose jti sorts last is in force" do
    a = ee("a", iat: @now, nbf: @now, exp: @now + @day, features: [])
    b = ee("b", iat: @now, nbf: @now, exp: @now + @day)

    assert Queue.in_force([b, a], @now) == b
    assert Queue.in_force([a, b], @now) == b
  end

  property "the order in which licenses arrive does not change which one is in force" do
    check all(
            licenses <- uniq_list_of(license(), uniq_fun: & &1.jti, max_length: 8),
            shuffled <- constant(Enum.shuffle(licenses)),
            at <- integer((@now - 40 * @day)..(@now + 40 * @day))
          ) do
      assert Queue.in_force(licenses, at) == Queue.in_force(shuffled, at)
      assert Enum.sort(Queue.held(licenses, at)) == Enum.sort(Queue.held(shuffled, at))
    end
  end

  test "when the last EE license's exp passes, the CE license is in force and the EE lapsed" do
    ce = ce("ce", iat: @now - 30 * @day)
    ee = ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now)

    assert Queue.state([ce, ee], @now - 1, @now) == :ee
    assert Queue.in_force([ce, ee], @now) == ce
    assert Queue.state([ce, ee], @now, @now) == :ee_lapsed
    refute Queue.enabled?([ce, ee], "sso", @now)

    # A day later the EE license is no longer kept, and the state says it lapsed all the same.
    assert Queue.held([ce, ee], @now + @day) == [ce]
    assert Queue.state([ce], @now + @day, @now) == :ee_lapsed
  end

  test "with no license in force, the installation is unregistered, even after an EE license" do
    ee = ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now)

    assert Queue.state([ee], @now, @now) == :unregistered
    assert Queue.state([], @now, @now) == :unregistered
  end

  test "after an EE license with report none ends, the CE license with report none issued with it holds" do
    old_ce = %{ce("old-ce", iat: @now - 60 * @day) | report: 7}
    ee = %{ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now) | report: :none}
    new_ce = %{ce("new-ce", iat: @now - 30 * @day) | report: :none}

    assert Queue.in_force([old_ce, ee, new_ce], @now).report == :none

    assert Queue.held([old_ce, ee, new_ce], @now) |> Enum.map(& &1.jti) |> Enum.sort() == [
             "ee",
             "new-ce"
           ]
  end

  test "an EE license is kept until a day after its exp, then dropped" do
    ee = ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now)

    assert Queue.held([ee], @now + @day - 1) == [ee]
    assert Queue.held([ee], @now + @day) == []
  end

  test "an EE license is dropped once one with a later iat covers its whole period" do
    covered = ee("covered", iat: @now - @day, nbf: @now, exp: @now + 30 * @day)
    cover = ee("cover", iat: @now, nbf: @now, exp: @now + 60 * @day)
    shorter = ee("shorter", iat: @now + 1, nbf: @now, exp: @now + 10 * @day)

    assert Enum.sort(Queue.held([covered, cover, shorter], @now)) == Enum.sort([cover, shorter])
  end

  defp license do
    gen all(
          jti <- string(:alphanumeric, min_length: 1, max_length: 4),
          edition <- member_of([:ce, :ee]),
          iat <- integer((@now - 30 * @day)..@now),
          start <- integer(-30..30),
          days <- integer(1..30)
        ) do
      case edition do
        :ce -> ce(jti, iat: iat)
        :ee -> ee(jti, iat: iat, nbf: @now + start * @day, exp: @now + (start + days) * @day)
      end
    end
  end

  defp ce(jti, opts), do: license(jti, :ce, [], opts[:iat], opts[:iat], nil)

  defp ee(jti, opts),
    do:
      license(jti, :ee, Keyword.get(opts, :features, ["sso"]), opts[:iat], opts[:nbf], opts[:exp])

  defp license(jti, edition, features, iat, nbf, exp) do
    %License{
      jti: jti,
      edition: edition,
      org: "Kestrow",
      features: features,
      report: 7,
      iat: iat,
      nbf: nbf,
      exp: exp,
      kid: "kid",
      token: "token-#{jti}"
    }
  end
end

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
    assert Queue.state([], @now, Queue.no_ends()) == :unregistered
    refute Queue.enabled?([], "sso", @now)
  end

  test "a CE license is in force with no end, and turns no feature on" do
    ce = ce("ce", iat: @now)
    later = @now + 100 * 365 * @day

    assert Queue.in_force([ce], later) == ce
    assert Queue.state([ce], later, Queue.no_ends()) == :ce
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

    assert Queue.state([ce, ee], @now - 1, Queue.no_ends()) == :ee
    assert Queue.in_force([ce, ee], @now) == ce
    assert Queue.state([ce, ee], @now, Queue.no_ends()) == :ee_lapsed
    refute Queue.enabled?([ce, ee], "sso", @now)

    # A day later the EE license is no longer kept, and the end stored says it lapsed all the same.
    assert Queue.held([ce, ee], @now + @day) == [ce]
    assert Queue.state([ce], @now + @day, ends(@now, %{"sso" => @now})) == :ee_lapsed
  end

  test "with no license in force, the installation is unregistered, even after an EE license" do
    ee = ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now)

    assert Queue.state([ee], @now, Queue.no_ends()) == :unregistered
    assert Queue.state([], @now, ends(@now, %{})) == :unregistered
  end

  test "in a gap before an EE license bought ahead, the installation is CE, not lapsed" do
    ce = ce("ce", iat: @now - 30 * @day)
    ended = ee("ended", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now - @day)
    ahead = ee("ahead", iat: @now - 20 * @day, nbf: @now + @day, exp: @now + 30 * @day)

    assert Queue.state([ce, ended, ahead], @now, Queue.no_ends()) == :ce
    assert Queue.enterprise_ended([ce, ended, ahead], @now, Queue.no_ends()) == nil
    assert Queue.enterprise_ended([ce, ended], @now, Queue.no_ends()) == @now - @day
  end

  test "a feature an EE license in force names is on" do
    ee = ee("ee", iat: @now, nbf: @now, exp: @now + 30 * @day)

    assert Queue.feature([ce("ce", iat: @now), ee], "sso", @now, Queue.no_ends()) == :on
  end

  test "a feature no EE license ever named is not licensed, also on an installation that never held EE" do
    ee = ee("ee", iat: @now, nbf: @now, exp: @now + 30 * @day, features: ["other"])

    assert Queue.feature([ce("ce", iat: @now), ee], "sso", @now, Queue.no_ends()) ==
             {:not_licensed, nil}

    assert Queue.feature([ce("ce", iat: @now)], "sso", @now, Queue.no_ends()) ==
             {:not_licensed, nil}

    assert Queue.feature([], "sso", @now, Queue.no_ends()) == {:not_licensed, nil}
  end

  test "in a gap between two EE licenses a feature starts later, with the date the next one starts" do
    ended = ee("ended", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now - @day)
    ahead = ee("ahead", iat: @now - 20 * @day, nbf: @now + 2 * @day, exp: @now + 30 * @day)
    later = ee("later", iat: @now - 20 * @day, nbf: @now + 5 * @day, exp: @now + 60 * @day)
    licenses = [ce("ce", iat: @now - 30 * @day), ended, ahead, later]

    assert Queue.feature(licenses, "sso", @now, ends(@now - @day, %{"sso" => @now - @day})) ==
             {:starts_later, @now + 2 * @day}
  end

  test "after the last exp a feature lapsed on that date, before and after its end is stored" do
    ee = ee("ee", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now - 3600)
    ce = ce("ce", iat: @now - 30 * @day)

    assert Queue.feature([ce, ee], "sso", @now, Queue.no_ends()) == {:lapsed, @now - 3600}

    stored = ends(@now - 3600, %{"sso" => @now - 3600})
    assert Queue.feature([ce], "sso", @now + 2 * @day, stored) == {:lapsed, @now - 3600}
  end

  test "after a revocation a feature lapsed on the date stored, which a license that took over moves" do
    ce = ce("ce", iat: @now - 30 * @day)
    revoked_at = @now - 10 * @day

    assert Queue.feature([ce], "sso", @now, ends(revoked_at, %{"sso" => revoked_at})) ==
             {:lapsed, revoked_at}

    # A narrower license that ended later is the date the feature last stopped.
    narrower =
      ee("narrower", iat: @now - 9 * @day, nbf: @now - 9 * @day, exp: @now - @day, features: [])

    assert Queue.feature([ce, narrower], "sso", @now, ends(revoked_at, %{"sso" => revoked_at})) ==
             {:lapsed, revoked_at}

    again = ee("again", iat: @now - 9 * @day, nbf: @now - 9 * @day, exp: @now - @day)

    assert Queue.feature([ce, again], "sso", @now, ends(revoked_at, %{"sso" => revoked_at})) ==
             {:lapsed, @now - @day}
  end

  test "a feature is covered to the exp of the last license of an unbroken chain that names it" do
    current = ee("current", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now + 10 * @day)

    next =
      ee("next", iat: @now, nbf: @now + 10 * @day, exp: @now + 40 * @day, features: ["sso", "b"])

    after_gap = ee("after-gap", iat: @now, nbf: @now + 41 * @day, exp: @now + 90 * @day)
    licenses = [ce("ce", iat: @now - 30 * @day), %{current | features: ["sso", "a"]}, next]

    assert Queue.cover_ends(licenses, @now) == %{
             "sso" => @now + 40 * @day,
             "a" => @now + 10 * @day
           }

    assert Queue.cover_ends(licenses ++ [after_gap], @now) == Queue.cover_ends(licenses, @now)
  end

  test "a license that takes over at once with the same features moves the cover, and none is covered without EE" do
    current = ee("current", iat: @now - 30 * @day, nbf: @now - 30 * @day, exp: @now + 10 * @day)
    renewal = ee("renewal", iat: @now, nbf: @now + 5 * @day, exp: @now + 375 * @day)

    assert Queue.cover_ends([current, renewal], @now) == %{"sso" => @now + 375 * @day}
    assert Queue.cover_ends([ce("ce", iat: @now)], @now) == %{}
    assert Queue.cover_ends([], @now) == %{}
  end

  # D-247 (#2924): the warning before an EE license ends, and after it lapsed.
  describe "warning/4" do
    test "holds from 30 days before the end of an EE license with no successor, naming its features" do
      current =
        ee("current", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now + 30 * @day)

      licenses = [ce("ce", iat: @now - 300 * @day), %{current | features: ["sso", "a"]}]

      assert Queue.warning(licenses, @now - 1, Queue.no_ends(), ["sso", "a"]) == nil

      assert Queue.warning(licenses, @now, Queue.no_ends(), ["sso", "a"]) ==
               %{ends_at: @now + 30 * @day, threshold: :days_30, features: ["a", "sso"]}

      assert Queue.warning(licenses, @now + 23 * @day, Queue.no_ends(), ["sso", "a"]).threshold ==
               :days_7

      assert Queue.warning(licenses, @now + 29 * @day, Queue.no_ends(), ["sso", "a"]).threshold ==
               :days_1
    end

    test "holds before a gap, and names only the features a next license with fewer drops" do
      current =
        ee("current", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now + 10 * @day)

      current = %{current | features: ["sso", "a"]}
      after_gap = ee("after-gap", iat: @now, nbf: @now + 12 * @day, exp: @now + 400 * @day)
      fewer = ee("fewer", iat: @now, nbf: @now + 10 * @day, exp: @now + 400 * @day)

      assert Queue.warning([current, after_gap], @now, Queue.no_ends(), ["sso", "a"]) ==
               %{ends_at: @now + 10 * @day, threshold: :days_30, features: ["a", "sso"]}

      assert Queue.warning([current, fewer], @now, Queue.no_ends(), ["sso", "a"]) ==
               %{ends_at: @now + 10 * @day, threshold: :days_30, features: ["a"]}
    end

    test "does not hold when a license takes over at once with the same features, nor without EE" do
      current =
        ee("current", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now + 10 * @day)

      renewal = ee("renewal", iat: @now, nbf: @now + 5 * @day, exp: @now + 375 * @day)

      assert Queue.warning([current, renewal], @now, Queue.no_ends(), ["sso"]) == nil
      assert Queue.warning([ce("ce", iat: @now)], @now, Queue.no_ends(), ["sso"]) == nil
      assert Queue.warning([], @now, Queue.no_ends(), ["sso"]) == nil
    end

    test "names only the features this release knows, and none when it knows none of them" do
      current =
        ee("current", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now + 10 * @day)

      current = %{current | features: ["sso", "later"]}

      assert Queue.warning([current], @now, Queue.no_ends(), ["sso"]).features == ["sso"]
      assert Queue.warning([current], @now, Queue.no_ends(), []) == nil
    end

    test "after the lapse, says the day of the lapse, then the lapse for 30 days" do
      ended = ee("ended", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now)
      licenses = [ce("ce", iat: @now - 300 * @day), ended]

      assert Queue.warning(licenses, @now, Queue.no_ends(), ["sso"]) ==
               %{ends_at: @now, threshold: :lapse_day, features: ["sso"]}

      assert Queue.warning(licenses, @now + @day, Queue.no_ends(), ["sso"]) ==
               %{ends_at: @now, threshold: :lapsed, features: ["sso"]}

      stored = ends(@now, %{"sso" => @now})
      dropped = [ce("ce", iat: @now - 300 * @day)]

      assert Queue.warning(dropped, @now + 30 * @day - 1, stored, ["sso"]).threshold == :lapsed
      assert Queue.warning(dropped, @now + 30 * @day, stored, ["sso"]) == nil
    end

    test "after a revocation, the lapse is dated when the installation learned of it" do
      dropped = [ce("ce", iat: @now - 300 * @day)]
      stored = ends(@now - 2 * @day, %{"sso" => @now - 2 * @day})

      assert Queue.warning(dropped, @now, stored, ["sso"]) ==
               %{ends_at: @now - 2 * @day, threshold: :lapsed, features: ["sso"]}
    end

    test "says nothing in a gap, and nothing once a license turns the features on again" do
      ended = ee("ended", iat: @now - 300 * @day, nbf: @now - 300 * @day, exp: @now - @day)
      later = ee("later", iat: @now, nbf: @now + @day, exp: @now + 400 * @day)
      again = ee("again", iat: @now, nbf: @now - 1, exp: @now + 400 * @day)
      stored = ends(@now - @day, %{"sso" => @now - @day})

      assert Queue.warning([ended, later], @now, stored, ["sso"]) == nil
      assert Queue.warning([ended, again], @now, stored, ["sso"]) == nil
    end
  end

  describe "lapses/4" do
    test "groups the lapsed features by the day each ended, the latest first" do
      dropped = [ce("ce", iat: @now - 300 * @day)]
      stored = ends(@now, %{"sso" => @now, "a" => @now - 90 * @day, "b" => @now})

      assert Queue.lapses(dropped, @now + @day, stored, ["sso", "a", "b"]) == [
               %{ended_at: @now, features: ["b", "sso"]},
               %{ended_at: @now - 90 * @day, features: ["a"]}
             ]

      assert Queue.lapses(dropped, @now + @day, stored, ["sso"]) == [
               %{ended_at: @now, features: ["sso"]}
             ]
    end
  end

  test "lapses/4 says two ends on one UTC day as one lapse, at the later of the two" do
    dropped = [ce("ce", iat: @now - 300 * @day)]
    day = div(@now, @day) * @day
    stored = ends(@now, %{"a" => day + 3600, "b" => day + 5 * 3600})

    assert Queue.lapses(dropped, @now + 2 * @day, stored, ["a", "b"]) == [
             %{ended_at: day + 5 * 3600, features: ["a", "b"]}
           ]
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

  defp ends(enterprise, features), do: %{enterprise: enterprise, features: features}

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

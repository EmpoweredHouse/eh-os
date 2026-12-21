defmodule Ehos.Licensing.KeysTest do
  # D-212, D-254: the keys and revocations the release carries in priv/licensing/keys.json.
  # Each kid is its key's thumbprint, each key has one of the five roles and an online mark, each
  # edition has exactly one recovery key, and against main's copy no kid disappears (a key leaves
  # `keys` only into `revoked_kids`, except D-255's two laptop keys, which no release carried)
  # and no revoked jti disappears before a day after its license's exp. A planned rotation lists
  # two keys of one role, then revokes the old one.
  use ExUnit.Case, async: true

  import Ehos.LicensingFixtures

  alias Ehos.Licensing.{Keys, License}

  @moduletag evidence: "D-212"

  @file_path "priv/licensing/keys.json"
  @day 86_400
  @sub "installation-identifier"
  @now 1_800_000_000

  test "the release's file reads, and each kid is its key's thumbprint" do
    assert {:ok, %Keys{} = keys} = @file_path |> File.read!() |> Keys.parse()
    assert Enum.all?(keys.keys, fn {kid, %{jwk: jwk}} -> JOSE.JWK.thumbprint(jwk) == kid end)
  end

  test "the release's file holds a key that signs each edition's licenses" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    signs =
      for {kid, key} <- keys.keys,
          not MapSet.member?(keys.revoked_kids, kid),
          not Keys.recovery?(key.role),
          uniq: true,
          do: key.edition

    assert Enum.sort(signs) == [:ce, :ee]
  end

  # D-254, "All five keys are new": the release trusts none of D-236's four keys. Each stays in
  # the file for good, as a revoked kid, so a license one of them signed is refused as revoked.
  @d236_kids [
    "OirH9frg3uXHmpZl6grrZhZiUPz95IVjhJ5kXKX7SFA",
    "o0U7hMLr9VfLxkY-pdzRT8FUYbILA1CvdvE1ydxzxww",
    "pVjiaKDrAUbg1R57UL6VFRDiLdzjME_f5Tquo3roaTs",
    "2ddusoVp5NdltebmBz2uXU-bOXafctd-6pmAYCNXvPs"
  ]

  test "the release's file trusts none of D-236's four keys and lists each as revoked" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert @d236_kids |> Enum.filter(&Map.has_key?(keys.keys, &1)) == []
    assert @d236_kids |> Enum.reject(&MapSet.member?(keys.revoked_kids, &1)) == []
  end

  # A planned rotation's release carries two keys of one role, so the test asks for each role in
  # force, not for one key of each; Keys.parse/1 holds the recovery keys to one of each edition.
  test "the release's file trusts a key of each of D-254's roles" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    trusted = for {kid, key} <- keys.keys, not MapSet.member?(keys.revoked_kids, kid), do: key

    assert trusted |> Enum.map(& &1.role) |> Enum.uniq() |> Enum.sort() ==
             Enum.sort([
               :community,
               :enterprise,
               :closed_network,
               :community_recovery,
               :enterprise_recovery
             ])
  end

  # D-254: the mark follows the role, so a key the license server holds is held to the rules of a
  # key marked online; a hand-written entry copied from another role is caught here.
  test "each key of the release's file is marked online unless it is the closed-network key" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert for({kid, key} <- keys.keys, key.online != (key.role != :closed_network), do: kid) ==
             []
  end

  # A planned rotation revokes the old key of a role, never every key of it: each signing role in
  # force in main's file keeps a key in force. Which of two keys is revoked no file can show.
  test "against main's file, each signing role in force keeps a key that is not revoked" do
    {:ok, current} = @file_path |> File.read!() |> Keys.parse()

    case main_copy() do
      nil -> :ok
      previous -> assert roles_lost(previous, current) == []
    end
  end

  # The license server's staging and preview environments sign with throwaway keys, which their
  # environment templates hold: D-236's Community keys, then D-254's Community and Enterprise
  # keys. Every installation must refuse them, so none is in the release's file.
  @throwaway_kids [
    "urWzQ_-uQuvOVfOCTITFQJNKyBaZGP1BbDye9pWKj2g",
    "OTLtQEFjNEtXA001xCDbvXEgkapbDmYDIxH3Q5Ls1XY",
    # D-254's staging and previews keys, a Community and an Enterprise key each.
    "BlbWFnmRnr5asURnccOPl0Pm48FQGb1oNuFRTwltmq4",
    "-srt7Mv5ldYpmiZGlFicgX_vH2xAYNfiZTubaqqz1ag",
    "Xdi7MCeoIa4H3VSykAOcffgpJORN541d5d4B6R4FwiY",
    "-XfEKjQy1UbEo2dFumKed68VM1tmV4QrTXImW1Qqqeo"
  ]

  test "the release's file holds no throwaway key of the license server" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert @throwaway_kids |> Enum.filter(&Map.has_key?(keys.keys, &1)) == []
  end

  test "the five roles parse, each with its edition and its online mark" do
    roles = ~w(community enterprise closed_network community_recovery enterprise_recovery)
    entries = Enum.map(roles, &entry(new_key(), &1, &1 != "closed_network"))

    assert {:ok, %Keys{keys: keys}} = Keys.parse(file(entries, [], []))

    assert keys |> Map.values() |> Enum.map(&{&1.role, &1.edition, &1.online}) |> Enum.sort() ==
             Enum.sort([
               {:community, :ce, true},
               {:enterprise, :ee, true},
               {:closed_network, :ee, false},
               {:community_recovery, :ce, true},
               {:enterprise_recovery, :ee, true}
             ])
  end

  test "a file without exactly one recovery key of each edition in force is refused" do
    ce = entry(new_key(), "community_recovery", true)
    ee = entry(new_key(), "enterprise_recovery", true)
    old = entry(new_key(), "enterprise_recovery", true)
    refused = {:error, "the file does not hold exactly one recovery key of each edition"}

    assert {:ok, %Keys{}} = Keys.parse(file([ce, ee, old], [old["kid"]], []))
    assert Keys.parse(file([ce, ee, old], [], [])) == refused
    assert Keys.parse(file([ce], [], [])) == refused
    assert Keys.parse(file([ce, ee], [ee["kid"]], [])) == refused
  end

  # D-255: the Community and Enterprise keys made on a laptop on 21 December 2026 left the file for
  # the keys made in Cloud KMS before any release carried them, so with no entry in revoked_kids.
  # They are the only kids that may leave main's file that way. Only a per-commit image of main
  # carried them, and their seeds are deleted once the license server signs through KMS.
  @never_released_kids [
    "ttP-Dvk9OYIplSQNtoQfxX7xRMXlMPIFFUD_0kviDUo",
    "81Ljl4jVkDHswHcq4aYcW8j_1Cd8isM82w3Ab1cNvzg"
  ]

  test "against main's file, no kid disappears and no revoked jti before a day after its exp" do
    {:ok, current} = @file_path |> File.read!() |> Keys.parse()

    case main_copy() do
      nil ->
        :ok

      previous ->
        assert removed(previous, current, System.os_time(:second)) --
                 Enum.map(@never_released_kids, &{:key, &1}) == []
    end
  end

  test "the release's file neither trusts nor revokes the laptop's Community and Enterprise keys" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert @never_released_kids |> Enum.filter(&Map.has_key?(keys.keys, &1)) == []
    assert @never_released_kids |> Enum.filter(&MapSet.member?(keys.revoked_kids, &1)) == []
  end

  test "the comparison names a key or a revocation that went too soon" do
    keys = signing_key()
    now = 1_800_000_000

    previous = %{
      trusted([keys])
      | revoked_kids: MapSet.new(["old-kid"]),
        revoked_jtis: %{"ended" => now - @day - 1, "running" => now}
    }

    empty = trusted([])

    assert removed(previous, previous, now) == []

    # A release that stops trusting a key lists its kid in revoked_kids: the key is not lost.
    retired = %{
      previous
      | keys: %{},
        revoked_kids: MapSet.new(["old-kid" | Map.keys(previous.keys)])
    }

    assert removed(previous, retired, now) == []

    assert Enum.sort(removed(previous, empty, now)) ==
             Enum.sort([
               {:key, kid(keys, :ce)},
               {:key, kid(keys, :ee)},
               {:revoked_kid, "old-kid"},
               {:revoked_jti, "running"}
             ])
  end

  describe "a planned rotation (D-254)" do
    setup do
      roles = [:community, :enterprise, :closed_network]

      recovery = [
        entry(new_key(), "community_recovery", true),
        entry(new_key(), "enterprise_recovery", true)
      ]

      %{
        old: Map.new(roles, &{&1, new_key()}),
        new: Map.new(roles, &{&1, new_key()}),
        recovery: recovery
      }
    end

    test "a file with two keys of each signing role reads, and a license from either key holds",
         c do
      assert {:ok, %Keys{} = keys} = Keys.parse(rotation_file(c, []))

      for {role, key} <- Enum.concat(c.old, c.new) do
        assert {:ok, %License{kid: kid}} =
                 License.verify(rotation_license(role, key), context(keys))

        assert kid == JOSE.JWK.thumbprint(key)
      end
    end

    test "a second recovery key of an edition in force is still refused", c do
      second = entry(new_key(), "enterprise_recovery", true)

      assert Keys.parse(rotation_file(c, [], [second])) ==
               {:error, "the file does not hold exactly one recovery key of each edition"}
    end

    test "the release that lists the old keys as revoked stops trusting them, with no statement",
         c do
      {:ok, before} = Keys.parse(rotation_file(c, []))
      old_kids = Enum.map(c.old, fn {_role, key} -> JOSE.JWK.thumbprint(key) end)
      {:ok, later} = Keys.parse(rotation_file(c, old_kids))

      for {role, key} <- c.old do
        assert License.verify(rotation_license(role, key), context(later)) ==
                 {:error, :kid_revoked}
      end

      for {role, key} <- c.new do
        assert {:ok, %License{}} = License.verify(rotation_license(role, key), context(later))
      end

      assert removed(before, later, @now) == []
    end
  end

  test "a key that is not its thumbprint, a private key, or a list of another shape is refused" do
    key = new_key()
    {_modules, private} = JOSE.JWK.to_map(key)
    kid = JOSE.JWK.thumbprint(key)
    entry = entry(key, "closed_network", false)

    recovery = [
      entry(new_key(), "community_recovery", true),
      entry(new_key(), "enterprise_recovery", true)
    ]

    parse = fn keys, kids, jtis -> Keys.parse(file(keys ++ recovery, kids, jtis)) end

    assert {:ok, %Keys{keys: %{^kid => %{role: :closed_network, edition: :ee, online: false}}}} =
             parse.([entry], [], [])

    assert parse.([%{entry | "kid" => "another"}], [], []) ==
             {:error, "the kid another is not its key's thumbprint"}

    refused =
      {:error,
       "a key is not an Ed25519 public key with its kid, its role (community, enterprise, " <>
         "closed_network, community_recovery or enterprise_recovery) and its online mark"}

    assert parse.([Map.merge(private, Map.delete(entry, "x"))], [], []) == refused
    assert parse.([Map.delete(entry, "role")], [], []) == refused
    assert parse.([Map.delete(entry, "online")], [], []) == refused
    assert parse.([%{entry | "online" => "false"}], [], []) == refused

    # D-236's roles, with the edition they named, are not read.
    for role <- ~w(signing standby) do
      assert parse.([Map.put(%{entry | "role" => role}, "edition", "ee")], [], []) == refused
    end

    assert parse.([entry, entry], [], []) == {:error, "the key #{kid} is listed twice"}

    assert parse.([], [1], []) == {:error, "revoked_kids holds something other than a kid"}

    assert parse.([], [], [%{"jti" => "a"}]) ==
             {:error, "revoked_jtis holds something other than a jti with its exp"}

    assert Keys.parse("[]") == {:error, "not an object of keys, revoked_kids and revoked_jtis"}
  end

  defp entry(key, role, online) do
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    Map.merge(public, %{"kid" => JOSE.JWK.thumbprint(key), "role" => role, "online" => online})
  end

  # Two keys of each signing role, the old and the new, with one recovery key of each edition; the
  # kids in `revoked` move from `keys` to `revoked_kids`, and `extra` entries are added.
  defp rotation_file(c, revoked, extra \\ []) do
    signing =
      for {role, key} <- Enum.concat(c.old, c.new),
          JOSE.JWK.thumbprint(key) not in revoked,
          do: entry(key, Atom.to_string(role), role != :closed_network)

    file(signing ++ c.recovery ++ extra, revoked, [])
  end

  # A license that `role`'s key may sign: a CE license that reports, an EE license that reports
  # for 30 days, or an EE license with report none, for the closed-network key.
  defp rotation_license(:community, key), do: sign(key, claims(@sub, @now))
  defp rotation_license(:enterprise, key), do: sign(key, ee_claims(@sub, @now))

  defp rotation_license(:closed_network, key),
    do: sign(key, Map.put(ee_claims(@sub, @now), "report", "none"))

  # The enterprise key's EE license comes only in the answer to a report.
  defp context(keys) do
    %{
      keys: keys.keys,
      revoked_kids: keys.revoked_kids,
      revoked_jtis: MapSet.new(),
      sub: @sub,
      now: @now,
      margin: 0,
      from_report: true
    }
  end

  defp file(keys, kids, jtis),
    do: Jason.encode!(%{"keys" => keys, "revoked_kids" => kids, "revoked_jtis" => jtis})

  # What `current` lost of `previous` that D-212 keeps: every kid, trusted or revoked, and every
  # revoked jti until a day after its exp. A trusted kid may move to revoked_kids, as a planned
  # rotation's later release moves the old key, and the release of D-254's keys moved D-236's
  # (D-254). The test against main's file excuses D-255's two laptop keys, which no release carried.
  defp removed(previous, current, now) do
    keys =
      for kid <- Map.keys(previous.keys),
          not Map.has_key?(current.keys, kid),
          not MapSet.member?(current.revoked_kids, kid),
          do: {:key, kid}

    kids =
      for kid <- previous.revoked_kids,
          not MapSet.member?(current.revoked_kids, kid),
          do: {:revoked_kid, kid}

    jtis =
      for {jti, exp} <- previous.revoked_jtis,
          exp + @day > now,
          not Map.has_key?(current.revoked_jtis, jti),
          do: {:revoked_jti, jti}

    keys ++ kids ++ jtis
  end

  # The signing roles with a key in force in `previous`, main's file as `listed/1` reads it, that
  # have none in `current`.
  defp roles_lost(previous, current) do
    in_force =
      for {kid, key} <- current.keys,
          not MapSet.member?(current.revoked_kids, kid),
          into: MapSet.new(),
          do: Atom.to_string(key.role)

    for {kid, %{"role" => role}} <- previous.keys,
        role in ~w(community enterprise closed_network),
        not MapSet.member?(previous.revoked_kids, kid),
        not MapSet.member?(in_force, role),
        uniq: true,
        do: role
  end

  # main's copy: origin/main in a developer's checkout; in CI's, which has two commits and no
  # origin/main, the first parent of the commit checked out, which is main for a pull request's
  # merge commit and the commit before for a push to main.
  defp main_copy do
    base =
      if git(["rev-parse", "--verify", "--quiet", "origin/main^{commit}"]) == 0,
        do: "origin/main",
        else: "HEAD^1"

    cond do
      git(["cat-file", "-e", "#{base}:#{@file_path}"]) == 0 ->
        {content, 0} = System.cmd("git", ["show", "#{base}:#{@file_path}"])
        listed(content)

      git(["rev-parse", "--verify", "--quiet", "#{base}^{commit}"]) == 0 ->
        nil

      true ->
        flunk("neither origin/main nor HEAD^1 is in this checkout: run git fetch origin main")
    end
  end

  # What the comparison reads of a file, whichever form it has: main's copy may be in the form an
  # earlier release reads, such as D-236's roles, which Keys.parse/1 refuses.
  defp listed(content) do
    %{"keys" => keys, "revoked_kids" => kids, "revoked_jtis" => jtis} = Jason.decode!(content)

    %{
      keys: Map.new(keys, &{Map.fetch!(&1, "kid"), &1}),
      revoked_kids: MapSet.new(kids),
      revoked_jtis: Map.new(jtis, &{Map.fetch!(&1, "jti"), Map.fetch!(&1, "exp")})
    }
  end

  defp git(args) do
    {_output, status} = System.cmd("git", args, stderr_to_stdout: true)
    status
  end
end

defmodule Ehos.Licensing.KeysTest do
  # D-212, D-236 (#2589): the keys and revocations the release carries in priv/licensing/keys.json.
  # Each kid is its key's thumbprint, each edition has a signing key and one standby key, and
  # against main's copy no kid disappears and no revoked jti disappears before a day after its
  # license's exp.
  use ExUnit.Case, async: true

  import Ehos.LicensingFixtures

  alias Ehos.Licensing.Keys

  @moduletag evidence: "D-212"

  @file_path "priv/licensing/keys.json"
  @day 86_400

  test "the release's file reads, and each kid is its key's thumbprint" do
    assert {:ok, %Keys{} = keys} = @file_path |> File.read!() |> Keys.parse()
    assert Enum.all?(keys.keys, fn {kid, %{jwk: jwk}} -> JOSE.JWK.thumbprint(jwk) == kid end)
  end

  test "the release's file holds a signing key and one standby key of each edition" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert incomplete(keys) == []
  end

  # D-236: the license server's staging and ephemeral environments sign with throwaway Community
  # keys, which a preview's environment template holds. Every installation must refuse them. The
  # list is ehos_license's priv/licensing/keys.json less these four keys: change it with that file.
  @throwaway_kids [
    "urWzQ_-uQuvOVfOCTITFQJNKyBaZGP1BbDye9pWKj2g",
    "OTLtQEFjNEtXA001xCDbvXEgkapbDmYDIxH3Q5Ls1XY"
  ]

  test "the release's file holds no throwaway key of the license server" do
    {:ok, keys} = @file_path |> File.read!() |> Keys.parse()

    assert @throwaway_kids |> Enum.filter(&Map.has_key?(keys.keys, &1)) == []
  end

  test "the count names an edition without a signing key or without exactly one standby key" do
    {_modules, %{} = jwk} = new_key() |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    key = fn edition, role -> %{jwk: JOSE.JWK.from_map(jwk), edition: edition, role: role} end

    complete = %{
      trusted([])
      | keys: %{
          "ce" => key.(:ce, :signing),
          "ce-standby" => key.(:ce, :standby),
          "ee" => key.(:ee, :signing),
          "ee-standby" => key.(:ee, :standby),
          "ee-old" => key.(:ee, :standby)
        },
        revoked_kids: MapSet.new(["ee-old"])
    }

    assert incomplete(complete) == []

    assert incomplete(%{complete | keys: Map.drop(complete.keys, ["ce", "ee-standby"])}) ==
             [{:ce, :signing}, {:ee, :standby}]

    assert incomplete(%{complete | revoked_kids: MapSet.new()}) == [{:ee, :standby}]
  end

  test "against main's file, no kid disappears and no revoked jti before a day after its exp" do
    {:ok, current} = @file_path |> File.read!() |> Keys.parse()

    case main_copy() do
      nil -> :ok
      previous -> assert removed(previous, current, System.os_time(:second)) == []
    end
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

    assert Enum.sort(removed(previous, empty, now)) ==
             Enum.sort([
               {:key, kid(keys, :ce)},
               {:key, kid(keys, :ee)},
               {:revoked_kid, "old-kid"},
               {:revoked_jti, "running"}
             ])
  end

  test "a key that is not its thumbprint, a private key, or a list of another shape is refused" do
    key = new_key()
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    {_modules, private} = JOSE.JWK.to_map(key)
    kid = JOSE.JWK.thumbprint(key)

    file = fn keys, kids, jtis ->
      Jason.encode!(%{"keys" => keys, "revoked_kids" => kids, "revoked_jtis" => jtis})
    end

    entry = Map.merge(public, %{"kid" => kid, "edition" => "ee", "role" => "standby"})

    assert {:ok, %Keys{keys: %{^kid => %{edition: :ee, role: :standby}}}} =
             Keys.parse(file.([entry], [], []))

    assert {:ok, %Keys{keys: %{^kid => %{edition: :ce, role: :signing}}}} =
             Keys.parse(file.([%{entry | "role" => "signing", "edition" => "ce"}], [], []))

    assert Keys.parse(file.([%{entry | "kid" => "another"}], [], [])) ==
             {:error, "the kid another is not its key's thumbprint"}

    refused =
      {:error,
       "a key is not an Ed25519 public key with its kid, its edition, ce or ee, and its role, signing or standby"}

    assert Keys.parse(file.([Map.merge(private, Map.delete(entry, "x"))], [], [])) == refused
    assert Keys.parse(file.([Map.delete(entry, "role")], [], [])) == refused
    assert Keys.parse(file.([%{entry | "role" => "primary"}], [], [])) == refused
    assert Keys.parse(file.([Map.delete(entry, "edition")], [], [])) == refused
    assert Keys.parse(file.([%{entry | "edition" => "both"}], [], [])) == refused

    assert Keys.parse(file.([entry, entry], [], [])) == {:error, "the key #{kid} is listed twice"}

    assert Keys.parse(file.([], [1], [])) ==
             {:error, "revoked_kids holds something other than a kid"}

    assert Keys.parse(file.([], [], [%{"jti" => "a"}])) ==
             {:error, "revoked_jtis holds something other than a jti with its exp"}

    assert Keys.parse("[]") == {:error, "not an object of keys, revoked_kids and revoked_jtis"}
  end

  # D-236: besides revoked keys, each edition has a signing key and exactly one standby key.
  defp incomplete(keys) do
    roles =
      for {kid, key} <- keys.keys,
          not MapSet.member?(keys.revoked_kids, kid),
          do: {key.edition, key.role}

    for edition <- [:ce, :ee],
        {role, holds?} <- [signing: &(&1 >= 1), standby: &(&1 == 1)],
        not holds?.(Enum.count(roles, &(&1 == {edition, role}))),
        do: {edition, role}
  end

  # What `current` lost of `previous` that D-212 keeps: every kid, trusted or revoked, and every
  # revoked jti until a day after its exp.
  defp removed(previous, current, now) do
    keys =
      for kid <- Map.keys(previous.keys), not Map.has_key?(current.keys, kid), do: {:key, kid}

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
        {:ok, keys} = Keys.parse(content)
        keys

      git(["rev-parse", "--verify", "--quiet", "#{base}^{commit}"]) == 0 ->
        nil

      true ->
        flunk("neither origin/main nor HEAD^1 is in this checkout: run git fetch origin main")
    end
  end

  defp git(args) do
    {_output, status} = System.cmd("git", args, stderr_to_stdout: true)
    status
  end
end

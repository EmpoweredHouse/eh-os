defmodule Ehos.Ei.PseudonymsTest do
  # A recipient keeps its pseudonyms for years, so their values are pinned here: each was computed
  # apart from this code, from the form `Ehos.Ei.Pseudonyms` describes.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Ei.Pseudonyms

  doctest Pseudonyms

  @master String.duplicate("k", 32)
  @recipient "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10"
  @other_recipient "1a2b3c4d-0000-4000-8000-000000000001"
  @lines "production/planning/untyped:id"
  @pattern ~r/\Ap[1-9][0-9]*_[A-Za-z0-9_-]{22}\z/

  test "derives a recipient's key of a generation with HKDF from the installation's key" do
    assert Base.encode16(Pseudonyms.key(@master, @recipient, 1), case: :lower) ==
             "c2da6ff1c49a3141fa0ff1d9a89bb18aa369a5a99cc57a084b185768d53b065d"
  end

  test "gives each identifier the same pseudonym, for one recipient and one generation" do
    first = Pseudonyms.key(@master, @recipient, 1)
    second = Pseudonyms.key(@master, @recipient, 2)

    assert [
             Pseudonyms.pseudonym(first, 1, @lines, 42),
             Pseudonyms.pseudonym(first, 1, @lines, "42"),
             Pseudonyms.pseudonym(first, 1, "ehos/person", "person_7f3a"),
             Pseudonyms.pseudonym(second, 2, @lines, 42),
             Pseudonyms.pseudonym(second, 2, @lines, "42"),
             Pseudonyms.pseudonym(second, 2, "ehos/person", "person_7f3a")
           ] == [
             "p1_w7nhr-Ykzmj8wNDCWWbsyA",
             "p1_IdhBdRfb3UxNLxH9pIxezA",
             "p1_6fmpPwSqVifPeBW46EOYmA",
             "p2_Tm6ElrXXvOi1_OQ8wjyt7w",
             "p2_ag17iQCG3reuIEEqJ1AS5A",
             "p2_41r8lh40BqSIQv_4hT7ZFA"
           ]
  end

  test "gives another recipient another pseudonym of the same identifier" do
    key = Pseudonyms.key(@master, @other_recipient, 1)
    assert Pseudonyms.pseudonym(key, 1, @lines, 42) == "p1_tiK26DfBtliOElg2PW-LjQ"
  end

  property "every pseudonym is the generation and 22 characters of base64url" do
    check all generation <- positive_integer(),
              domain <- string(:printable, max_length: 80),
              id <- one_of([integer(), string(:printable, max_length: 80)]) do
      key = Pseudonyms.key(@master, @recipient, generation)
      pseudonym = Pseudonyms.pseudonym(key, generation, domain, id)

      assert pseudonym =~ @pattern
      assert String.starts_with?(pseudonym, "p#{generation}_")
    end
  end

  test "names the pseudonym key by a fingerprint that gives none of it away" do
    assert Pseudonyms.fingerprint(@master) ==
             "35da87ce8e7871fe51c25a79016d73a6558dc86bdc370bb786398f7d27a900ea"

    refute Pseudonyms.fingerprint(@master) =~ Base.encode16(@master, case: :lower)
  end

  # The guide has a person compare a key that they found with the fingerprint EHOS knows.
  @tag :tmp_dir
  test "names a key as the command of the installation guide does", %{tmp_dir: dir} do
    key = Base.encode64(:crypto.strong_rand_bytes(32))
    file = Path.join(dir, "ei-pseudonym-key")
    File.write!(file, key <> "\n")

    assert [command] =
             Regex.run(~r/^perl -MDigest::SHA.*$/m, File.read!("docs/INSTALLING.md"))

    command = String.replace(command, "/somewhere/else/ei-pseudonym-key", file)

    assert System.cmd("bash", ["-e", "-c", command], stderr_to_stdout: true) ==
             {Pseudonyms.fingerprint(key) <> "\n", 0}
  end

  describe "hkdf/4" do
    # RFC 5869, appendix A, test cases 1 to 3: HKDF with SHA-256.
    test "derives the RFC's test vectors" do
      assert hex(
               Pseudonyms.hkdf(
                 :binary.copy(<<0x0B>>, 22),
                 bytes(0x00..0x0C),
                 bytes(0xF0..0xF9),
                 42
               )
             ) ==
               "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"

      assert hex(Pseudonyms.hkdf(bytes(0x00..0x4F), bytes(0x60..0xAF), bytes(0xB0..0xFF), 82)) ==
               "b11e398dc80327a1c8e7f78c596a49344f012eda2d4efad8a050cc4c19afa97c" <>
                 "59045a99cac7827271cb41c65e590e09da3275600c2f09b8367793a9aca3db71" <>
                 "cc30c58179ec3e87c14c01d5c1f3434f1d87"

      assert hex(Pseudonyms.hkdf(:binary.copy(<<0x0B>>, 22), "", "", 42)) ==
               "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8"
    end
  end

  defp bytes(range), do: range |> Enum.to_list() |> :binary.list_to_bin()
  defp hex(binary), do: Base.encode16(binary, case: :lower)
end

defmodule Ehos.IgnoredAdvisoriesTest do
  # D-257 (#2828): `mix.exs` acknowledges two advisories of cloak and cloak_ecto because EHOS does
  # not call the modules they are in. Code that starts to call one must not stay acknowledged.
  use ExUnit.Case, async: true

  # Each acknowledged advisory, and a pattern of the last part of the names of the modules it is
  # in: an alias leaves only that part in the code that calls one, `alias Cloak.Ciphers.AES.{CTR,
  # GCM}` less, on one line or several.
  @patterns %{
    "EEF-CVE-2026-95105" => "\\bCTR\\b",
    "EEF-CVE-2026-94206" => "PBKDF2"
  }

  test "every advisory mix.exs acknowledges names the modules it is in" do
    assert Enum.sort(Mix.Project.config()[:hex][:ignore_advisories]) ==
             Enum.sort(Map.keys(@patterns))
  end

  test "no code of EHOS names a module of an acknowledged advisory" do
    named =
      for path <- Path.wildcard("{lib,config}/**/*.{ex,exs}"),
          advisory <- named(File.read!(path)),
          do: {path, advisory}

    assert named == []
  end

  test "a module of an acknowledged advisory is found by any name an alias leaves" do
    for text <- [
          "Cloak.Ciphers.AES.CTR",
          "alias Cloak.Ciphers.AES.{CTR, GCM}",
          "alias Cloak.Ciphers.AES.{\n  GCM,\n  CTR\n}",
          "{CTR, tag: \"AES.CTR.V1\"}"
        ],
        do: assert(named(text) == ["EEF-CVE-2026-95105"])

    assert named("use Cloak.Ecto.PBKDF2") == ["EEF-CVE-2026-94206"]
    assert named("{Cloak.Ciphers.AES.GCM, tag: \"AES.GCM.V1\"}") == []
  end

  defp named(text),
    do: for({advisory, pattern} <- @patterns, text =~ Regex.compile!(pattern), do: advisory)
end

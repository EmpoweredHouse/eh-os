defmodule Ehos.IgnoredAdvisoriesTest do
  # D-257 (#2828): `mix.exs` acknowledges two advisories of cloak and cloak_ecto because EHOS does
  # not call the modules they are in. Code that starts to call one must not stay acknowledged.
  use ExUnit.Case, async: true

  # Each acknowledged advisory, and the last part of the names of the modules it is in: an alias
  # leaves only that part in the code that calls one, and `alias Cloak.Ciphers.AES.{CTR, GCM}`
  # less.
  @modules %{
    "EEF-CVE-2026-95105" => ["AES.CTR", "CTR}", "CTR,"],
    "EEF-CVE-2026-94206" => ["PBKDF2"]
  }

  test "every advisory mix.exs acknowledges names the modules it is in" do
    assert Enum.sort(Mix.Project.config()[:hex][:ignore_advisories]) ==
             Enum.sort(Map.keys(@modules))
  end

  test "no code of EHOS names a module of an acknowledged advisory" do
    named =
      for path <- Path.wildcard("{lib,config}/**/*.{ex,exs}"),
          text = File.read!(path),
          module <- Enum.flat_map(@modules, fn {_advisory, modules} -> modules end),
          String.contains?(text, module),
          do: {path, module}

    assert named == []
  end
end

defmodule Ehos.Dev.PinsTest do
  # D-92: eh-os installs with the ehos_platform it pins, by the commit of a tag, in mix.exs and in
  # mix.lock alike: moving the pin in one and not the other fails here.
  use ExUnit.Case, async: true

  test "mix.lock pins ehos_platform from ehos-tools by the commit mix.exs names" do
    [_, lock_commit] =
      Regex.run(
        ~r/"ehos_platform": \{:git, "https:\/\/github\.com\/EmpoweredHouse\/ehos-tools\.git", "([0-9a-f]{40})"/,
        File.read!("mix.lock")
      )

    [_, exs_commit] =
      Regex.run(
        ~r/\{:ehos_platform, "[^"]+",\s+github: "EmpoweredHouse\/ehos-tools",\s+sparse: "packages\/ehos_platform",\s+ref: "([0-9a-f]{40})"\}/,
        File.read!("mix.exs")
      )

    assert lock_commit == exs_commit
  end
end

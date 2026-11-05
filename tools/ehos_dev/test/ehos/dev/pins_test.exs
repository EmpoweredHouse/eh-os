defmodule Ehos.Dev.PinsTest do
  # D-92: eh-os installs with the ehos_platform it pins, by the commit of a tag, in the tools'
  # mix.exs (D-159) and in mix.lock alike: moving the pin in one and not the other fails here.
  use ExUnit.Case, async: true

  test "mix.lock pins ehos_platform from ehos-tools by the commit the tools' mix.exs names" do
    [_, lock_commit] =
      Regex.run(
        ~r/"ehos_platform": \{:git, "https:\/\/github\.com\/EmpoweredHouse\/ehos-tools\.git", "([0-9a-f]{40})"/,
        File.read!(Ehos.Dev.path("mix.lock"))
      )

    [_, exs_commit] =
      Regex.run(
        ~r/\{:ehos_platform, "[^"]+",\s+github: "EmpoweredHouse\/ehos-tools",\s+sparse: "packages\/ehos_platform",\s+ref: "([0-9a-f]{40})"\}/,
        File.read!(Ehos.Dev.path("tools/ehos_dev/mix.exs"))
      )

    assert lock_commit == exs_commit
  end

  # D-159: eh-os's console and the tools' diagrams both take ehos_design, from one deps/ and one
  # mix.lock, so the two mix.exs files must name one ref; Renovate moves them together.
  test "eh-os and its tools pin ehos_design at one commit, the one mix.lock holds" do
    pins =
      for file <- ["mix.exs", "tools/ehos_dev/mix.exs"] do
        [_, ref] =
          Regex.run(
            ~r/\{:ehos_design, "[^"]+",\s+github: "EmpoweredHouse\/ehos-tools",\s+sparse: "packages\/ehos_design",\s+ref: "([0-9a-f]{40})"\}/,
            File.read!(Ehos.Dev.path(file))
          )

        ref
      end

    [_, locked] =
      Regex.run(
        ~r/"ehos_design": \{:git, "https:\/\/github\.com\/EmpoweredHouse\/ehos-tools\.git", "([0-9a-f]{40})"/,
        File.read!(Ehos.Dev.path("mix.lock"))
      )

    assert pins == [locked, locked]
  end

  # The server check installs OpenTofu, Helm and kubectl at the versions .tool-versions names, and
  # ehosctl runs them at the ones its ehos_platform pins (EhosPlatform.Tools). The ehos_platform
  # pinned here stands for the one in the ehosctl release Ehos.Dev.Ehosctl pins, which moves with
  # it: a bump of one without the other leaves the check with no tool ehosctl will run.
  test ".tool-versions names OpenTofu, Helm and kubectl at the versions ehos_platform pins" do
    named =
      for line <- String.split(File.read!(Ehos.Dev.path(".tool-versions")), "\n", trim: true),
          [tool, version | _] <- [String.split(line)],
          not String.starts_with?(tool, "#"),
          into: %{},
          do: {tool, version}

    for %{tool: tool, version: version} <- EhosPlatform.Tools.all() do
      assert named[tool] == version,
             "#{tool}: .tool-versions says #{named[tool]}, ehos_platform #{version}"
    end
  end
end

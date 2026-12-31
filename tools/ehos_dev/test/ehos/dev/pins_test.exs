defmodule Ehos.Dev.PinsTest do
  # D-92: eh-os installs with the ehos_platform it pins, by the commit of a tag, in the tools'
  # mix.exs (D-159) and in mix.lock alike: moving the pin in one and not the other fails here.
  use ExUnit.Case, async: true

  alias EhosPlatform.K3d.Definition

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

  # D-268: the developer's cluster and `ehosctl local`'s are made by ehos_platform's code, with
  # the k3d it pins, which .tool-versions gives developers and the Cluster job, and the k3s it pins,
  # which every OpenTofu module installs on a server, so the cluster tests run what servers run
  # (D-148). A bump of one alone fails here.
  @tag evidence: "D-268"
  test "k3d and k3s are ehos_platform's, in .tool-versions and in every OpenTofu module" do
    named =
      for line <- String.split(File.read!(Ehos.Dev.path(".tool-versions")), "\n", trim: true),
          [tool, version | _] <- [String.split(line)],
          into: %{},
          do: {tool, version}

    assert named["k3d"] == EhosPlatform.Tools.k3d().version

    # rancher/k3s tags `v1.37.1-k3s1` the release k3s's installer calls `v1.37.1+k3s1`.
    k3s = String.replace(Definition.k3s(), "-k3s", "+k3s")
    modules = Path.wildcard(Ehos.Dev.path("deploy/tofu/*/variables.tf"))
    assert length(modules) == 4

    for variables <- modules do
      [_, version] =
        Regex.run(
          ~r/variable "k3s_version" \{.*?\n  default\s*=\s*"([^"]+)"/s,
          File.read!(variables)
        )

      assert {variables, version} == {variables, k3s}
    end
  end

  # #2016: the closing test's builds link the image's Erlang and Elixir into mise under the
  # versions .tool-versions names, so an image left behind would run an older toolchain under the
  # new names.
  test "the events applications' builds run the Erlang and Elixir .tool-versions names" do
    pins =
      for line <- File.read!(Ehos.Dev.path(".tool-versions")) |> String.split("\n", trim: true),
          [tool, version] <- [String.split(line)],
          into: %{},
          do: {tool, version}

    [elixir | _otp] = String.split(pins["elixir"], "-otp-")

    for file <- ["init.Dockerfile", "manifest.Dockerfile"] do
      [_, image_elixir, image_erlang] =
        Regex.run(
          ~r/FROM docker\.io\/hexpm\/elixir:([0-9.]+)-erlang-([0-9.]+)-/,
          File.read!(Ehos.Dev.path("tools/ehos_dev/priv/events/" <> file))
        )

      assert {file, image_elixir, image_erlang} == {file, elixir, pins["erlang"]}
    end
  end
end

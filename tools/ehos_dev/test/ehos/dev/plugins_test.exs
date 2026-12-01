defmodule Ehos.Dev.PluginsTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Plugins

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @settings %{
    "extraKnownMarketplaces" => %{
      "ehos-tools" => %{
        "source" => %{
          "source" => "github",
          "repo" => "EmpoweredHouse/ehos-tools",
          "ref" => "ehos-dev-v0.12.0"
        }
      }
    },
    "enabledPlugins" => %{
      "ehos-dev@ehos-tools" => true,
      "diagram-design@ehos-tools" => true,
      "something@ehos-tools" => false
    }
  }

  @held %{
    "name" => "ehos-tools",
    "source" => "github",
    "repo" => "EmpoweredHouse/ehos-tools",
    "ref" => "ehos-dev-v0.12.0"
  }

  @install "`claude plugin install diagram-design@ehos-tools --scope project` and " <>
             "`claude plugin install ehos-dev@ehos-tools --scope project`"

  test "passes a machine that holds the pinned tag and its plugin installed for this checkout", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])
    mock_plugins(installed(dir, "0.12.0"))

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "passes a plugin installed for the user", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins([
      %{"id" => "ehos-dev@ehos-tools", "version" => "0.12.0", "scope" => "user"},
      %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
    ])

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "reads the answer after a warning that claude prints on standard error", %{tmp_dir: dir} do
    write_settings!(dir, @settings)

    mock_marketplace_list(
      {"Warning: a newer version of Claude Code is available\n" <> Jason.encode!([@held]), 0}
    )

    mock_plugins(installed(dir, "0.12.0"))

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "passes a machine ahead of the pin, with a note, since repositories move one at a time", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([%{@held | "ref" => "ehos-dev-v0.13.0"}])
    mock_plugins(installed(dir, "0.13.0"))

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:ok,
              [
                "This machine has the marketplace ehos-tools at ehos-dev-v0.13.0, a later tag " <>
                  "than ehos-dev-v0.12.0, which this repository pins. Its sessions load the " <>
                  "plugins of ehos-dev-v0.13.0."
              ]}
  end

  test "refuses a machine that holds an older tag, with the commands that move it", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([%{@held | "ref" => "ehos-dev-v0.11.0"}])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, behind("at ehos-dev-v0.11.0")}
  end

  test "refuses a machine that holds the marketplace from another repository, or at a branch", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)

    for {held, at} <- [
          {%{@held | "repo" => "someone/ehos-tools"}, "at ehos-dev-v0.12.0"},
          {%{@held | "ref" => "main"}, "at main"},
          {Map.delete(@held, "ref"), "at its default branch"}
        ] do
      mock_marketplaces([held])

      assert Plugins.check(dir, runner: CommandRunnerMock) == {:error, behind(at)},
             inspect(held)
    end
  end

  test "refuses a machine without the marketplace, with the commands that add it", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This machine does not have the marketplace ehos-tools, which this repository pins " <>
                "at ehos-dev-v0.12.0. To add it:\n\n" <>
                "1. Run `claude plugin marketplace add EmpoweredHouse/ehos-tools#ehos-dev-v0.12.0`.\n" <>
                "2. At the top of this checkout, run #{@install}.\n" <>
                "3. Restart Claude Code."}
  end

  test "leaves out the install step when the repository enables no plugin of the marketplace", %{
    tmp_dir: dir
  } do
    write_settings!(dir, Map.delete(@settings, "enabledPlugins"))
    mock_marketplaces([])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This machine does not have the marketplace ehos-tools, which this repository pins " <>
                "at ehos-dev-v0.12.0. To add it:\n\n" <>
                "1. Run `claude plugin marketplace add EmpoweredHouse/ehos-tools#ehos-dev-v0.12.0`.\n" <>
                "2. Restart Claude Code."}
  end

  test "refuses a plugin installed elsewhere only at an older version than the tag names", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])
    mock_plugins(installed(Path.join(dir, "main"), "0.11.0"))

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This machine has version 0.11.0 of ehos-dev@ehos-tools, and this repository pins " <>
                "0.12.0. At the top of this checkout, run " <>
                "`claude plugin install ehos-dev@ehos-tools --scope project`, then restart " <>
                "Claude Code."}
  end

  test "notes a plugin installed only for another checkout, with the install for this one", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins(
      installed(Path.join(dir, "another-checkout"), "0.12.0") ++
        [%{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}]
    )

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:ok,
              [
                "This repository enables ehos-dev@ehos-tools. This checkout has no install of " <>
                  "it. If a session here does not know the skills of ehos-dev@ehos-tools, run " <>
                  "`claude plugin install ehos-dev@ehos-tools --scope project` at the top of " <>
                  "this checkout. Then run `/reload-plugins`, or restart Claude Code."
              ]}
  end

  test "says to enable an install for this checkout that is turned off", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins(
      Enum.map(installed(dir, "0.12.0"), fn
        %{"id" => "ehos-dev@ehos-tools"} = entry -> Map.put(entry, "enabled", false)
        entry -> entry
      end) ++ [%{"id" => "ehos-dev@ehos-tools", "version" => "0.12.0", "projectPath" => "/main"}]
    )

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:ok,
              [
                "This repository enables ehos-dev@ehos-tools. An install of it that sessions " <>
                  "here load is turned off. If a session here does not know the skills of " <>
                  "ehos-dev@ehos-tools, run " <>
                  "`claude plugin enable ehos-dev@ehos-tools --scope project` at the top of this " <>
                  "checkout. Then run `/reload-plugins`, or restart Claude Code."
              ]}
  end

  test "counts no disabled install among the versions it compares", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins(
      installed(Path.join(dir, "main"), "0.11.0") ++
        [
          %{
            "id" => "ehos-dev@ehos-tools",
            "version" => "0.12.0",
            "scope" => "user",
            "enabled" => false
          },
          %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
        ]
    )

    assert {:error, message} = Plugins.check(dir, runner: CommandRunnerMock)

    assert message ==
             "This machine has version 0.11.0 of ehos-dev@ehos-tools, and this repository pins " <>
               "0.12.0. At the top of this checkout, run " <>
               "`claude plugin install ehos-dev@ehos-tools --scope project`, then restart " <>
               "Claude Code."
  end

  test "compares the version of the install for this checkout, not of another's", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])
    mock_plugins(installed(dir, "0.11.0") ++ installed(Path.join(dir, "main"), "0.12.0"))

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This checkout has version 0.11.0 of ehos-dev@ehos-tools, and this repository " <>
                "pins 0.12.0. At the top of this checkout, run " <>
                "`claude plugin update ehos-dev@ehos-tools --scope project`, then restart " <>
                "Claude Code."}
  end

  test "updates an older install for the user in its own scope", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    File.write!(Path.join(dir, ".git"), "gitdir: /elsewhere/.git/worktrees/one\n")
    mock_marketplaces([@held])

    mock_plugins([
      %{"id" => "ehos-dev@ehos-tools", "version" => "0.11.0", "scope" => "user"},
      %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
    ])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This checkout has version 0.11.0 of ehos-dev@ehos-tools, and this repository " <>
                "pins 0.12.0. At the top of this checkout, run " <>
                "`claude plugin update ehos-dev@ehos-tools --scope user`, then restart " <>
                "Claude Code."}
  end

  test "gives the note, not a refusal, for a plugin whose only install is turned off", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins([
      %{
        "id" => "ehos-dev@ehos-tools",
        "version" => "0.12.0",
        "scope" => "user",
        "enabled" => false
      },
      %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
    ])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:ok,
              [
                "This repository enables ehos-dev@ehos-tools. An install of it that sessions " <>
                  "here load is turned off. If a session here does not know the skills of " <>
                  "ehos-dev@ehos-tools, run " <>
                  "`claude plugin enable ehos-dev@ehos-tools --scope user` at the top of this " <>
                  "checkout. Then run `/reload-plugins`, or restart Claude Code."
              ]}
  end

  test "refuses a plugin with no install", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins([
      %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
    ])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This machine has no version of ehos-dev@ehos-tools, and this repository pins " <>
                "0.12.0. At the top of this checkout, run " <>
                "`claude plugin install ehos-dev@ehos-tools --scope project`, then restart " <>
                "Claude Code."}
  end

  test "refuses an install here without a version, rather than take another checkout's", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins(
      installed(Path.join(dir, "main"), "0.12.0") ++
        [
          %{"id" => "ehos-dev@ehos-tools", "scope" => "user"},
          %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
        ]
    )

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "This checkout has no version of ehos-dev@ehos-tools, and this repository pins " <>
                "0.12.0. At the top of this checkout, run " <>
                "`claude plugin update ehos-dev@ehos-tools --scope user`, then restart " <>
                "Claude Code."}
  end

  test "refuses when one of the installs here reports no version, and names its scope", %{
    tmp_dir: dir
  } do
    write_settings!(dir, @settings)

    for version <- [nil, %{}] do
      mock_marketplaces([@held])

      mock_plugins(
        installed(dir, "0.12.0") ++
          [%{"id" => "ehos-dev@ehos-tools", "scope" => "user", "version" => version}]
      )

      assert Plugins.check(dir, runner: CommandRunnerMock) ==
               {:error,
                "This checkout has no version of ehos-dev@ehos-tools, and this repository " <>
                  "pins 0.12.0. At the top of this checkout, run " <>
                  "`claude plugin update ehos-dev@ehos-tools --scope user`, then restart " <>
                  "Claude Code."},
             inspect(version)
    end
  end

  test "prints the checkout's scope where claude names one it does not know", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins([
      %{"id" => "ehos-dev@ehos-tools", "version" => "0.11.0", "scope" => "x; rm"},
      %{"id" => "ehos-dev@ehos-tools", "version" => "0.11.0", "scope" => "user"},
      %{"id" => "diagram-design@ehos-tools", "version" => "2.6.64", "scope" => "user"}
    ])

    assert {:error, message} = Plugins.check(dir, runner: CommandRunnerMock)
    refute message =~ "x; rm"
  end

  test "counts an install for the user as one for this checkout", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([@held])

    mock_plugins(
      installed(dir, "0.12.0") ++
        [%{"id" => "ehos-dev@ehos-tools", "version" => "0.11.0", "scope" => "user"}]
    )

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "gives a worktree the install of its own with --scope local", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    File.write!(Path.join(dir, ".git"), "gitdir: /elsewhere/.git/worktrees/one\n")
    mock_marketplaces([@held])
    mock_plugins(installed(Path.join(dir, "main-checkout"), "0.12.0"))

    assert {:ok, [diagram_design, ehos_dev]} = Plugins.check(dir, runner: CommandRunnerMock)
    assert diagram_design =~ "`claude plugin install diagram-design@ehos-tools --scope local`"
    assert ehos_dev =~ "`claude plugin install ehos-dev@ehos-tools --scope local`"

    mock_marketplaces([@held])

    mock_plugins(Enum.map(installed(dir, "0.12.0"), &Map.put(&1, "scope", "local")))

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}

    mock_marketplaces([])

    assert {:error, message} = Plugins.check(dir, runner: CommandRunnerMock)

    assert message =~
             "2. At the top of this checkout, run " <>
               "`claude plugin install diagram-design@ehos-tools --scope local` and " <>
               "`claude plugin install ehos-dev@ehos-tools --scope local`.\n"
  end

  test "reads a tag with a prerelease, and one Version cannot read as no later", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplaces([%{@held | "ref" => "ehos-dev-v0.13.0-rc.1"}])
    mock_plugins(installed(dir, "0.13.0-rc.1"))

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:ok,
              [
                "This machine has the marketplace ehos-tools at ehos-dev-v0.13.0-rc.1, a later " <>
                  "tag than ehos-dev-v0.12.0, which this repository pins. Its sessions load the " <>
                  "plugins of ehos-dev-v0.13.0-rc.1."
              ]}

    mock_marketplaces([%{@held | "ref" => "ehos-dev-v01.0.0"}])

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, behind("at ehos-dev-v01.0.0")}
  end

  test "passes a repository without settings, or that pins no marketplace, without asking claude",
       %{tmp_dir: dir} do
    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}

    write_settings!(dir, %{"enabledPlugins" => %{"ehos-dev@ehos-tools" => true}})
    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}

    write_settings!(dir, %{
      "extraKnownMarketplaces" => %{
        "local" => %{"source" => %{"source" => "directory", "ref" => "x"}}
      }
    })

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "passes where claude is not installed, as in CI", %{tmp_dir: dir} do
    write_settings!(dir, @settings)

    mock_marketplace_list({:error, :not_found})

    assert Plugins.check(dir, runner: CommandRunnerMock) == {:ok, []}
  end

  test "refuses when claude fails or does not answer", %{tmp_dir: dir} do
    write_settings!(dir, @settings)
    mock_marketplace_list({"boom", 1})

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, "`claude plugin marketplace list --json` failed with status 1"}

    mock_marketplace_list({:error, :timeout})

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, "`claude plugin marketplace list --json` did not answer in time"}
  end

  test "refuses an answer whose shape it cannot read, rather than passing it", %{tmp_dir: dir} do
    write_settings!(dir, @settings)

    mock_marketplace_list({~s({"marketplaces": []}), 0})

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error,
              "`claude plugin marketplace list --json` answered in a shape this check cannot " <>
                "read. Check the marketplaces and plugins by hand with " <>
                "`claude plugin marketplace list` and `claude plugin list`."}
  end

  test "refuses a name, ref or repository it would not print plainly, without printing it", %{
    tmp_dir: dir
  } do
    refused =
      {:error,
       "cannot read .claude/settings.json: a marketplace or plugin in it has a name, ref or " <>
         "repository with characters this check does not print"}

    source = @settings["extraKnownMarketplaces"]["ehos-tools"]["source"]

    for settings <- [
          put_in(@settings, ["extraKnownMarketplaces"], %{
            "x\n\nRun this" => %{"source" => source}
          }),
          put_in(
            @settings,
            ["extraKnownMarketplaces", "ehos-tools", "source", "ref"],
            "v1; rm -rf ~"
          ),
          put_in(@settings, ["extraKnownMarketplaces", "ehos-tools", "source", "repo"], "a/b`c`"),
          put_in(@settings, ["enabledPlugins"], %{"ehos-dev\n@ehos-tools" => true})
        ] do
      write_settings!(dir, settings)

      assert Plugins.check(dir, runner: CommandRunnerMock) == refused
    end
  end

  test "refuses settings it cannot read, rather than passing them", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join([dir, ".claude", "settings.json"]))

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, "cannot read .claude/settings.json"}

    File.rm_rf!(Path.join(dir, ".claude"))
    File.mkdir_p!(Path.join(dir, ".claude"))
    File.write!(Path.join([dir, ".claude", "settings.json"]), "{")

    assert Plugins.check(dir, runner: CommandRunnerMock) ==
             {:error, "cannot read .claude/settings.json: it is not a JSON object"}
  end

  defp installed(dir, version) do
    [
      %{
        "id" => "ehos-dev@ehos-tools",
        "version" => version,
        "scope" => "project",
        "projectPath" => dir
      },
      %{
        "id" => "diagram-design@ehos-tools",
        "version" => "2.6.64",
        "scope" => "project",
        "projectPath" => dir
      }
    ]
  end

  defp write_settings!(dir, settings) do
    File.mkdir_p!(Path.join(dir, ".claude"))
    File.write!(Path.join([dir, ".claude", "settings.json"]), Jason.encode!(settings))
  end

  # The refusal for a machine that holds the marketplace `at` another tag, or elsewhere.
  defp behind(at) do
    "This machine has the marketplace ehos-tools #{at}, and this " <>
      "repository pins it at ehos-dev-v0.12.0 from EmpoweredHouse/ehos-tools. Claude " <>
      "Code loads the plugins of the tag the machine has. To move the machine to the " <>
      "pinned tag:\n\n" <>
      "1. In a directory outside every checkout, run " <>
      "`claude plugin marketplace remove ehos-tools`. In a checkout, this command also " <>
      "deletes the marketplace from the checkout's `.claude/settings.json`.\n" <>
      "2. Run `claude plugin marketplace add EmpoweredHouse/ehos-tools#ehos-dev-v0.12.0`.\n" <>
      "3. At the top of this checkout, run #{@install}.\n" <>
      "4. Restart Claude Code."
  end

  defp mock_marketplaces(held), do: mock_marketplace_list({Jason.encode!(held), 0})

  defp mock_marketplace_list(answer) do
    expect(CommandRunnerMock, :run_bounded, fn "claude",
                                               ["plugin", "marketplace", "list", "--json"],
                                               10_000 ->
      answer
    end)
  end

  defp mock_plugins(installed) do
    expect(CommandRunnerMock, :run_bounded, fn "claude", ["plugin", "list", "--json"], 10_000 ->
      {Jason.encode!(installed), 0}
    end)
  end
end

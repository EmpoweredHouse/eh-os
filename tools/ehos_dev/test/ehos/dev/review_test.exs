defmodule Ehos.Dev.ReviewTest do
  # Runs real git in a throwaway repository: the marks live where git says they do.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Review
  alias EhosPlatform.CommandRunnerImpl

  doctest Review

  setup :verify_on_exit!

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    repo = Path.join(tmp_dir, "repo")
    File.mkdir_p!(repo)
    git!(repo, ["init", "--quiet", "--initial-branch=main"])
    commit!(repo, "first")
    %{repo: repo}
  end

  test "a commit is unreviewed until it is recorded", %{repo: repo} do
    assert {:error, message} = Review.check(dir: repo)
    assert message =~ "has not been reviewed"
    assert message =~ "mix ehos.review record"

    assert {:ok, _message} = Review.record(dir: repo)
    assert Review.check(dir: repo) == :ok
  end

  test "a new commit after the review is unreviewed again", %{repo: repo} do
    {:ok, _message} = Review.record(dir: repo)
    commit!(repo, "after the review")

    assert {:error, _message} = Review.check(dir: repo)
  end

  test "refuses to record while changes are uncommitted, which the mark would not cover", %{
    repo: repo
  } do
    File.write!(Path.join(repo, "pending.txt"), "not committed")

    assert Review.record(dir: repo) ==
             {:error,
              "the working tree has uncommitted changes; commit them, review, then record"}

    assert {:error, _unreviewed} = Review.check(dir: repo)
  end

  test "every worktree of the repository sees the same marks", %{repo: repo, tmp_dir: tmp_dir} do
    worktree = Path.join(tmp_dir, "worktree")
    git!(repo, ["worktree", "add", "--quiet", "--detach", worktree])

    {:ok, _message} = Review.record(dir: worktree)

    assert Review.check(dir: repo) == :ok
  end

  test "keeps the marks out of the working tree", %{repo: repo} do
    {:ok, _message} = Review.record(dir: repo)

    assert git!(repo, ["status", "--porcelain"]) == ""
  end

  test "says what failed when the directory is not a repository" do
    # Outside this repository, or git would find it by walking up.
    dir = Path.join(System.tmp_dir!(), "ehos-review-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:error, message} = Review.check(dir: dir)
    assert message =~ "`git rev-parse HEAD` failed"
  end

  describe "hook_dir/1" do
    test "follows a quoted `cd` at the start of the command" do
      input = %{
        "cwd" => "/repo",
        "tool_input" => %{"command" => ~s(cd "/work trees/wt"; gh pr create --fill)}
      }

      assert Review.hook_dir(input) == {:ok, "/work trees/wt"}
    end

    test "follows a single-quoted `cd`, relative to the session's directory" do
      input = %{"cwd" => "/repo", "tool_input" => %{"command" => "cd '../wt' && gh pr create"}}

      assert Review.hook_dir(input) == {:ok, "/wt"}
    end

    test "refuses a command that changes directory in a way it cannot follow" do
      for command <- [
            "(cd ../wt && gh pr create)",
            "pushd ../wt && gh pr create",
            "cd ../wt && cd sub && gh pr create",
            "git -C ../wt push && gh pr create"
          ] do
        assert Review.hook_dir(%{"cwd" => "/repo", "tool_input" => %{"command" => command}}) ==
                 {:error,
                  "cannot tell which working tree this command opens a pull request from; " <>
                    "run it as `cd <worktree> && gh pr create ...`"},
               command
      end
    end
  end

  describe "gate/2" do
    test "lets through a command that opens no pull request, without asking git", %{repo: repo} do
      assert Review.gate(hook(repo, "git status")) == :ok
    end

    test "refuses to open a pull request from an unreviewed commit", %{repo: repo} do
      assert {:error, message} = Review.gate(hook(repo, "gh pr create --fill"), project: repo)
      assert message =~ "has not been reviewed"
    end

    test "opens one from a reviewed commit, following a leading cd", %{repo: repo} do
      {:ok, _message} = Review.record(dir: repo)

      # The repository pins no plugin, so `claude` is not asked.
      assert Review.gate(hook("/somewhere/else", "cd #{repo} && gh pr create --fill"),
               project: repo
             ) ==
               :ok
    end

    test "refuses what it cannot read rather than letting it through" do
      assert Review.gate("not json") == {:error, "the hook's input is not a JSON object"}
      assert Review.gate(~s([1, 2])) == {:error, "the hook's input is not a JSON object"}

      assert Review.gate(~s({"tool_input": {"command": "gh pr create"}})) ==
               {:error, "the hook's input has no `cwd` or command"}
    end
  end

  describe "gate/2 in a checkout of another repository" do
    # git runs for real; the other repository's gate is what the test says it answers.
    setup %{tmp_dir: tmp_dir} do
      mock_programs_run_for_real()
      tools = Path.join(tmp_dir, "tools")
      File.mkdir_p!(tools)
      git!(tools, ["init", "--quiet", "--initial-branch=main"])
      commit!(tools, "first")
      %{tools: tools}
    end

    test "opens a pull request that the other repository's own gate lets through", %{
      repo: repo,
      tools: tools
    } do
      gate_in!(tools)
      input = hook(repo, "cd #{tools} && gh pr create --fill")
      review = Path.join(tools, "packages/review")

      expect(CommandRunnerMock, :run_env, fn "sh", ["-c", script], env ->
        assert script =~ "mix review gate"
        assert {"EHOS_GATE_DIR", review} in env
        assert {"EHOS_HOOK_INPUT", input} in env
        assert {"MIX_ENV", nil} in env
        {"", 0}
      end)

      assert Review.gate(input, runner: CommandRunnerMock, project: repo) == :ok
    end

    test "refuses with the other gate's words when it refuses, even if eh-os's mark is there",
         %{repo: repo, tools: tools} do
      gate_in!(tools)
      {:ok, _message} = Review.record(dir: tools)

      expect(CommandRunnerMock, :run_env, fn "sh", _args, _env ->
        {"0123456789ab has not been reviewed.\n", 2}
      end)

      assert Review.gate(hook(tools, "gh pr create --fill"),
               runner: CommandRunnerMock,
               project: repo
             ) == {:error, "0123456789ab has not been reviewed."}
    end

    test "refuses when the other gate fails to run, and shows why", %{repo: repo, tools: tools} do
      gate_in!(tools)

      expect(CommandRunnerMock, :run_env, fn "sh", _args, _env -> {"** (Mix) no deps\n", 1} end)

      assert {:error, message} =
               Review.gate(hook(tools, "gh pr create --fill"),
                 runner: CommandRunnerMock,
                 project: repo
               )

      assert message =~ "failed to run"
      assert message =~ "** (Mix) no deps"
    end

    test "refuses a repository that has no gate it knows, though eh-os's mark is there", %{
      repo: repo,
      tools: tools
    } do
      {:ok, _message} = Review.record(dir: tools)

      assert {:error, message} =
               Review.gate(hook(tools, "gh pr create --fill"),
                 runner: CommandRunnerMock,
                 project: repo
               )

      assert message =~ "another repository"
    end
  end

  describe "the plugins this machine holds" do
    # git runs for real; `claude` answers what the test says the machine holds.
    setup do
      mock_programs_run_for_real()
      :ok
    end

    test "refuses to record while the machine holds an older tag than the tree pins", %{
      repo: repo
    } do
      pin_marketplace!(repo)
      mock_held("ehos-dev-v0.11.0")

      assert Review.record(dir: repo, runner: CommandRunnerMock) == {:error, older()}

      assert {:error, _unreviewed} = Review.check(dir: repo)
    end

    test "refuses a reviewed commit while the machine holds an older tag than the session's tree pins",
         %{repo: repo} do
      pin_marketplace!(repo)
      mock_held("ehos-dev-v0.12.0")
      mock_installed()
      {:ok, _message} = Review.record(dir: repo, runner: CommandRunnerMock)

      mock_held("ehos-dev-v0.11.0")

      assert Review.gate(hook(repo, "gh pr create --fill"),
               runner: CommandRunnerMock,
               project: repo
             ) == {:error, older()}
    end

    test "opens a pull request while the machine holds a later tag, which is a note", %{
      repo: repo
    } do
      pin_marketplace!(repo)
      mock_held("ehos-dev-v0.12.0")
      mock_installed()
      {:ok, _message} = Review.record(dir: repo, runner: CommandRunnerMock)

      mock_held("ehos-dev-v0.13.0")
      mock_installed()

      assert Review.gate(hook(repo, "gh pr create --fill"),
               runner: CommandRunnerMock,
               project: repo
             ) == :ok
    end

    test "reads the pins of the session's project, not of the directory the session is in", %{
      repo: repo,
      tmp_dir: tmp_dir
    } do
      {:ok, _message} = Review.record(dir: repo, runner: CommandRunnerMock)

      project = Path.join(tmp_dir, "project")
      File.mkdir_p!(project)
      git!(project, ["init", "--quiet", "--initial-branch=main"])
      pin_marketplace!(project)
      mock_held("ehos-dev-v0.11.0")

      assert Review.gate(hook(repo, "gh pr create --fill"),
               runner: CommandRunnerMock,
               project: project
             ) == {:error, older()}
    end

    test "reads the pins at the top of the working tree, from any directory in it", %{repo: repo} do
      pin_marketplace!(repo)
      sub = Path.join(repo, "sub")
      File.mkdir_p!(sub)
      mock_held("ehos-dev-v0.13.0")
      mock_installed()

      assert Review.plugins(dir: sub, runner: CommandRunnerMock) ==
               {:ok,
                [
                  "This machine has the marketplace ehos-tools at ehos-dev-v0.13.0, a later " <>
                    "tag than ehos-dev-v0.12.0, which this repository pins. Its sessions load " <>
                    "the plugins of ehos-dev-v0.13.0."
                ]}
    end
  end

  test "removes marks older than 90 days when it records a new one", %{repo: repo} do
    {:ok, _message} = Review.record(dir: repo)

    marks =
      Path.join(
        git!(repo, ["rev-parse", "--path-format=absolute", "--git-common-dir"]),
        "ehos-review"
      )

    stale = Path.join(marks, String.duplicate("0", 40))
    File.write!(stale, "")
    File.touch!(stale, System.os_time(:second) - 91 * 86_400)
    commit!(repo, "next")

    {:ok, _message} = Review.record(dir: repo)

    refute File.exists?(stale)
    assert length(File.ls!(marks)) == 2
  end

  defp older do
    "This machine has the marketplace ehos-tools at ehos-dev-v0.11.0, and this repository " <>
      "pins it at ehos-dev-v0.12.0 from EmpoweredHouse/ehos-tools. Claude Code loads the " <>
      "plugins of the tag the machine has. To move the machine to the pinned tag:\n\n" <>
      "1. In a directory outside every checkout, run " <>
      "`claude plugin marketplace remove ehos-tools`. In a checkout, this command also " <>
      "deletes the marketplace from the checkout's `.claude/settings.json`.\n" <>
      "2. Run `claude plugin marketplace add EmpoweredHouse/ehos-tools#ehos-dev-v0.12.0`.\n" <>
      "3. At the top of this checkout, run `claude plugin install ehos-dev@ehos-tools --scope project`.\n" <>
      "4. Restart Claude Code."
  end

  defp pin_marketplace!(repo) do
    File.mkdir_p!(Path.join(repo, ".claude"))

    File.write!(
      Path.join([repo, ".claude", "settings.json"]),
      Jason.encode!(%{
        "extraKnownMarketplaces" => %{
          "ehos-tools" => %{
            "source" => %{"repo" => "EmpoweredHouse/ehos-tools", "ref" => "ehos-dev-v0.12.0"}
          }
        },
        "enabledPlugins" => %{"ehos-dev@ehos-tools" => true}
      })
    )

    git!(repo, ["add", ".claude"])
    commit!(repo, "pins a marketplace")
  end

  defp gate_in!(repo) do
    review = Path.join([repo, "packages", "review"])
    File.mkdir_p!(review)
    File.write!(Path.join(review, "mix.exs"), "")
    git!(repo, ["add", "packages"])
    commit!(repo, "a review gate")
  end

  defp hook(cwd, command),
    do:
      Jason.encode!(%{
        "cwd" => cwd,
        "tool_name" => "Bash",
        "tool_input" => %{"command" => command}
      })

  defp commit!(repo, message) do
    File.write!(Path.join(repo, "file.txt"), message)
    git!(repo, ["add", "file.txt"])

    git!(repo, [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.com",
      "commit",
      "--quiet",
      "-m",
      message
    ])
  end

  defp git!(repo, args) do
    {output, 0} = System.cmd("git", ["-C", repo | args], stderr_to_stdout: true)
    String.trim(output)
  end

  defp mock_programs_run_for_real, do: stub(CommandRunnerMock, :run, &CommandRunnerImpl.run/2)

  defp mock_held(ref) do
    expect(CommandRunnerMock, :run_bounded, fn "claude",
                                               ["plugin", "marketplace", "list", "--json"],
                                               _timeout ->
      {Jason.encode!([
         %{"name" => "ehos-tools", "repo" => "EmpoweredHouse/ehos-tools", "ref" => ref}
       ]), 0}
    end)
  end

  defp mock_installed do
    expect(CommandRunnerMock, :run_bounded, fn "claude", ["plugin", "list", "--json"], _timeout ->
      {Jason.encode!([
         %{"id" => "ehos-dev@ehos-tools", "version" => "0.12.0", "scope" => "user"}
       ]), 0}
    end)
  end
end

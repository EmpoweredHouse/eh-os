defmodule Ehos.Dev.Review do
  @moduledoc """
  Records that a commit was reviewed, and checks it before a pull request is opened.

  Every change is reviewed with `/code-review` before its pull request is opened (the
  `pre-pr-review` skill in `.claude/skills/`). Once the findings are fixed and `mix precommit`
  passes, `mix ehos.review record` marks `HEAD` as reviewed. A Claude Code hook
  (`.claude/settings.json`) runs `mix ehos.review gate` before `gh pr create` and refuses to go on
  when `HEAD` carries no mark.

  A mark is an empty file named after the commit, under `ehos-review/` in the repository's common
  git directory. It is never committed, every worktree of the repository sees it, and any new
  commit, amend or rebase leaves the new `HEAD` unmarked, so a review always covers what is sent.
  """

  alias Ehos.Dev.CommandRunner

  @marks "ehos-review"

  @doc """
  Marks the commit checked out in `:dir` (default: the current directory) as reviewed.

  Refuses when the working tree has uncommitted changes, which the mark would not cover.

  ## Options

    * `:runner` — the `Ehos.Dev.CommandRunner` to use. Defaults to running real programs.
    * `:dir` — the working tree. Defaults to the current directory.
  """
  # The mark's path comes from git's own answer, never from a request; this runs only in Mix tasks.
  # sobelow_skip ["Traversal.FileModule"]
  @spec record(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def record(opts \\ []) do
    {runner, dir} = options(opts)

    with {:ok, ""} <- git(runner, dir, ["status", "--porcelain"]) |> clean(),
         {:ok, commit} <- git(runner, dir, ["rev-parse", "HEAD"]),
         {:ok, path} <- mark(runner, dir, commit) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "")
      {:ok, "#{short(commit)} is marked as reviewed"}
    end
  end

  @doc """
  Returns `:ok` when the commit checked out in `:dir` was marked as reviewed, or says what to do.

  Same options as `record/1`.
  """
  # sobelow_skip ["Traversal.FileModule"]
  @spec check(keyword()) :: :ok | {:error, String.t()}
  def check(opts \\ []) do
    {runner, dir} = options(opts)

    with {:ok, commit} <- git(runner, dir, ["rev-parse", "HEAD"]),
         {:ok, path} <- mark(runner, dir, commit) do
      if File.exists?(path) do
        :ok
      else
        {:error,
         "#{short(commit)} has not been reviewed. Follow the pre-pr-review skill " <>
           "(.claude/skills/pre-pr-review): run /code-review on the change, fix what it finds, " <>
           "pass `mix precommit`, then `mix ehos.review record`, and open the pull request again."}
      end
    end
  end

  @doc """
  The working tree a Claude Code `PreToolUse` hook's command runs in, from the hook's input.

  That is the session's `cwd`, unless the command starts by changing into another directory, as
  `cd ../worktree && gh pr create` does.

      iex> Ehos.Dev.Review.hook_dir(%{"cwd" => "/repo", "tool_input" => %{"command" => "gh pr create"}})
      "/repo"

      iex> Ehos.Dev.Review.hook_dir(%{"cwd" => "/repo", "tool_input" => %{"command" => "cd ../wt && gh pr create"}})
      "/wt"
  """
  @spec hook_dir(map()) :: String.t()
  def hook_dir(%{"cwd" => cwd} = input) do
    command = get_in(input, ["tool_input", "command"]) || ""

    case Regex.run(~r/^\s*cd\s+(?:"([^"]+)"|'([^']+)'|([^\s;&]+))\s*(?:&&|;)/, command,
           capture: :all_but_first
         ) do
      nil -> cwd
      groups -> groups |> Enum.find(&(&1 != "")) |> Path.expand(cwd)
    end
  end

  defp options(opts) do
    {Keyword.get(opts, :runner, CommandRunner.System), Keyword.get(opts, :dir, ".")}
  end

  defp mark(runner, dir, commit) do
    with {:ok, git_dir} <-
           git(runner, dir, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) do
      {:ok, Path.join([git_dir, @marks, commit])}
    end
  end

  defp clean({:ok, ""}), do: {:ok, ""}

  defp clean({:ok, _changes}),
    do: {:error, "the working tree has uncommitted changes; commit them, review, then record"}

  defp clean(error), do: error

  defp git(runner, dir, args) do
    case runner.run("git", ["-C", dir | args]) do
      {output, 0} -> {:ok, String.trim(output)}
      {:error, :not_found} -> {:error, "`git` is not installed"}
      {output, _status} -> {:error, "`git #{Enum.join(args, " ")}` failed:\n" <> output}
    end
  end

  defp short(commit), do: String.slice(commit, 0, 12)
end

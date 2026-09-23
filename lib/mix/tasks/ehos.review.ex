defmodule Mix.Tasks.Ehos.Review do
  @shortdoc "Records or checks that the checked-out commit was reviewed"

  @moduledoc """
  Records that the checked-out commit was reviewed, and checks it before a pull request is opened.

      $ mix ehos.review record   # after /code-review, its fixes and `mix precommit`
      $ mix ehos.review check    # fails when HEAD is not marked as reviewed
      $ mix ehos.review gate     # the same check, as a Claude Code PreToolUse hook

  `gate` reads the hook's input from standard input, checks the working tree the command runs in,
  and exits with status 2, which makes Claude Code refuse the command and show why. The hook in
  `.claude/settings.json` runs it before `gh pr create`.

  See `Ehos.Dev.Review` for how a review is recorded, and the `pre-pr-review` skill in
  `.claude/skills/` for the review itself.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Review

  @impl Mix.Task
  def run(["record"]) do
    case Review.record() do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end

  def run(["check"]) do
    case Review.check() do
      :ok -> Mix.shell().info("HEAD is marked as reviewed")
      {:error, message} -> Mix.raise(message)
    end
  end

  def run(["gate"]) do
    dir = :stdio |> IO.read(:eof) |> Jason.decode!() |> Review.hook_dir()

    case Review.check(dir: dir) do
      :ok ->
        :ok

      {:error, message} ->
        # Exit status 2 is how a PreToolUse hook blocks a command; its stderr reaches Claude.
        IO.puts(:stderr, message)
        exit({:shutdown, 2})
    end
  end

  def run(_args), do: Mix.raise("Usage: mix ehos.review record | check | gate")
end

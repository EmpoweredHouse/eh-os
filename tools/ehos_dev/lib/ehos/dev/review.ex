defmodule Ehos.Dev.Review do
  @moduledoc """
  Records that a commit was reviewed, and checks it before a pull request is opened.

  Every change is reviewed before its pull request is opened (the `ehos-dev:pre-pr-review` skill,
  with this repository's part in `.claude/review.md`). Once the findings are settled and
  `mix precommit` passes, `mix ehos.review record` marks `HEAD` as reviewed. A Claude Code hook
  (`.claude/settings.json`) runs `mix ehos.review gate` before `gh pr create` and refuses to go on
  when `HEAD` carries no mark.

  A mark is an empty file named after the commit, under `ehos-review/` in the repository's common
  git directory. It is never committed, every worktree of the repository sees it, and any new
  commit, amend or rebase leaves the new `HEAD` unmarked, so a review always covers what is sent.

  Both `record/1` and the gate refuse, too, while this machine holds older Claude Code plugins
  than the repository's `.claude/settings.json` pins (`Ehos.Dev.Plugins.check/2`, ehos-tools
  T-22): the reviews would run with older skills than the ones the repository asks for. The check
  reads what the machine holds, not what a session loaded: a session that started before the
  machine moved keeps its older skills, and passes.
  """

  alias Ehos.Dev.Plugins
  alias EhosPlatform.CommandRunnerImpl

  @marks "ehos-review"
  # Where ehos-tools keeps its own review gate, `mix review gate`, and the remote its checkouts
  # come from: the one other repository whose gate this gate hands a checkout to.
  @other_gate "packages/review"
  @other_origin ~r{\A(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)EmpoweredHouse/ehos-tools(?:\.git)?\z}
  # A shell, because the other gate reads the hook's input from standard input, as its own hook
  # gives it, and `EhosPlatform.CommandRunner` gives a program none. The script is fixed: the
  # directory and the input's file are its arguments, never part of its text. A `cd` that fails
  # exits 3, so that its error is not read as the gate's refusal, 2. `exec` makes `mix` the
  # process a timeout kills, so that it does not run on alone.
  @delegate ~s(cd "$1" || exit 3; exec mix review gate < "$2")
  # The hook stops after 120 seconds (`.claude/settings.json`), and a hook Claude Code stops lets
  # the command run, while this gate refuses it. Before this run, the hook has started Mix, run git
  # and checked the plugins, whose `claude` calls take up to 20 seconds; 60 seconds leaves room
  # for that and a slow start.
  @other_gate_timeout 60_000
  # This run's Mix settings, taken out so that the other project builds as its own hook builds it.
  @mix_variables ~w(MIX_ENV MIX_EXS MIX_BUILD_PATH MIX_DEPS_PATH MIX_TARGET)
  @no_gate "this gate hands a checkout of another repository only to the review gate of " <>
             "EmpoweredHouse/ehos-tools' main working tree. Open the pull request from a " <>
             "session started in that repository."
  # Marks older than this are removed when a new one is recorded: their commits were long since
  # sent, amended or rebased away.
  @mark_lifetime_days 90

  @doc """
  Marks the commit checked out in `:dir` (default: the eh-os checkout, `Ehos.Dev.root/0`) as reviewed.

  Refuses when the working tree has uncommitted changes, which the mark would not cover, and while
  this machine holds older plugins than the working tree's `.claude/settings.json` pins
  (`plugins/1`).

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:dir` — the working tree. Defaults to the eh-os checkout, `Ehos.Dev.root/0`.
  """
  # The mark's path comes from git's own answer, never from a request; this runs only in Mix tasks.
  # sobelow_skip ["Traversal.FileModule"]
  @spec record(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def record(opts \\ []) do
    {runner, dir} = options(opts)

    with {:ok, ""} <- git(runner, dir, ["status", "--porcelain"]) |> clean(),
         {:ok, _notes} <- plugins(opts),
         {:ok, commit} <- git(runner, dir, ["rev-parse", "HEAD"]),
         {:ok, path} <- mark(runner, dir, commit) do
      File.mkdir_p!(Path.dirname(path))
      :ok = prune(Path.dirname(path))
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
         "#{short(commit)} has not been reviewed. Follow the ehos-dev:pre-pr-review skill " <>
           "(this repository's part is .claude/review.md): review the change, settle what the " <>
           "reviews find, pass `mix precommit`, then `mix ehos.review record`, and open the " <>
           "pull request again."}
      end
    end
  end

  @doc """
  Decides a Claude Code `PreToolUse` hook for a Bash command, given the hook's JSON input.

  A command that does not open a pull request passes. One that does passes only when the working
  tree it runs in has its `HEAD` marked as reviewed, and this machine holds the plugins that the
  `.claude/settings.json` of the session's project pins, or later ones (`plugins/1`). The pins
  come from the project the session started in, which the hook runs in, not from the session's
  current directory or the one the command changes into: the session trusted that project's
  settings, and the message the check prints reaches an assistant as commands. Anything the gate
  cannot understand is refused rather than let through: the hook exists to stop unreviewed pull
  requests, not to guess.

  A working tree of another repository than the session's project, such as an ehos-tools
  worktree an eh-os session works in, carries that repository's marks, not eh-os's. When the
  repository is ehos-tools (its `origin` is EmpoweredHouse/ehos-tools), the gate hands the
  input to ehos-tools' own gate, `mix review gate` in `packages/review` of the repository's main
  working tree, as ehos-tools' hook does from the project its session started in: that gate
  reads ehos-tools' marks, and the rules and pins of whatever the main working tree has checked
  out, which is the branch it judges when the pull request is opened from there. Its refusal is
  this gate's. It refuses, too, when it does not answer within 60 seconds, below the hook's own
  limit. Any other repository is refused, and so is a repository whose main working tree is
  bare.

  Same options as `record/1`, except `:dir`, which comes from the input, and:

    * `:project` — the session's project, whose pins are read. Defaults to the eh-os checkout,
      `Ehos.Dev.root/0`, which the hook changes into.
  """
  @spec gate(String.t(), keyword()) :: :ok | {:error, String.t()}
  def gate(json, opts \\ []) do
    with {:ok, input} <- decode(json),
         {:ok, command} <- command(input) do
      if command =~ "gh pr create", do: check_hook_dir(json, input, opts), else: :ok
    end
  end

  defp check_hook_dir(json, input, opts) do
    with {:ok, dir} <- hook_dir(input),
         {:ok, _notes} <- plugins(project_options(opts)),
         {:ok, repository} <- repository(dir, opts) do
      check_tree(repository, dir, json, opts)
    end
  end

  defp check_tree(:project, dir, _json, opts), do: check(Keyword.put(opts, :dir, dir))

  defp check_tree({:other, top}, _dir, json, opts) do
    {runner, _dir} = options(opts)

    with {:ok, main} <- main_checkout(runner, top),
         :ok <- ehos_tools(runner, main) do
      delegate(Path.join(main, @other_gate), json, opts)
    end
  end

  # The working tree belongs to the session's project when both share git's common directory, as
  # every worktree of one repository does.
  defp repository(dir, opts) do
    {runner, project} = options(project_options(opts))

    with {:ok, ours} <- common_dir(runner, project),
         {:ok, theirs} <- common_dir(runner, dir),
         {:ok, top} <- top(runner, dir) do
      {:ok, if(ours == theirs, do: :project, else: {:other, top})}
    end
  end

  # The repository's main working tree, the first that `git worktree list` names: what it has
  # checked out judges every worktree of it, as ehos-tools' own hook, run from the project its
  # session started in, does.
  defp main_checkout(runner, top) do
    with {:ok, list} <- git(runner, top, ["worktree", "list", "--porcelain"]) do
      first_worktree(list, top)
    end
  end

  defp first_worktree(list, top) do
    case Regex.run(~r/\Aworktree (.+)\n(bare$)?/m, list, capture: :all_but_first) do
      [main] -> {:ok, main}
      [main, "bare"] -> {:error, "#{main} is a bare repository: " <> @no_gate}
      nil -> {:error, "`git worktree list` named no main working tree for #{top}"}
    end
  end

  # The path comes from git's own answer, never from a request; this runs only in Mix tasks.
  # sobelow_skip ["Traversal.FileModule"]
  defp ehos_tools(runner, main) do
    origin =
      case git(runner, main, ["remote", "get-url", "origin"]) do
        {:ok, url} -> url
        {:error, _no_origin} -> ""
      end

    if origin =~ @other_origin and File.regular?(Path.join([main, @other_gate, "mix.exs"])) do
      :ok
    else
      {:error,
       "#{main} is a checkout of another repository than this session's, and not of " <>
         "EmpoweredHouse/ehos-tools: " <> @no_gate}
    end
  end

  # The hook's input goes in a file only this user reads, never on a command line, which every
  # user of the machine can read. Its name is random, so that no other user makes it first, and a
  # file left by a run that was killed never stops the next.
  # The path is this function's own, under the temporary directory; this runs only in Mix tasks.
  # sobelow_skip ["Traversal.FileModule"]
  defp delegate(review, json, opts) do
    {runner, _dir} = options(opts)
    name = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    input = Path.join(System.tmp_dir!(), "ehos-review-gate-" <> name)
    File.write!(input, "", [:exclusive])

    try do
      File.chmod!(input, 0o600)
      File.write!(input, json)
      unset = Enum.flat_map(@mix_variables, &["-u", &1])

      result =
        runner.run_bounded(
          "env",
          unset ++ ["sh", "-c", @delegate, "sh", review, input],
          @other_gate_timeout
        )

      delegated(result, review)
    after
      File.rm(input)
    end
  end

  defp delegated({_output, 0}, _review), do: :ok
  defp delegated({output, 2}, _review), do: {:error, String.trim(output)}
  defp delegated({:error, :not_found}, _review), do: {:error, "`env` is not installed"}

  defp delegated({:error, :timeout}, review) do
    {:error,
     "the review gate in #{review} (`mix review gate`) did not answer within " <>
       "#{div(@other_gate_timeout, 1000)} seconds, so the pull request is refused. Build it " <>
       "first: run `mix compile` in the directory #{inspect(review)}, and try again."}
  end

  defp delegated({output, _status}, review) do
    {:error,
     "the review gate in #{review} (`mix review gate`) failed to run, so the pull request is " <>
       "refused. Fix this error and try again:\n" <> String.trim(output)}
  end

  @doc """
  Checks that this machine holds the Claude Code plugins that the `.claude/settings.json` at the
  top of the working tree in `:dir` pins, or later ones (`Ehos.Dev.Plugins.check/2`). A `:dir`
  outside any git repository is refused, as for `record/1`.

  Returns `{:ok, notes}`, a note for each marketplace the machine holds at a later tag than the
  pin and for each plugin it enables that has no enabled install for the checkout or for the
  user, or `{:error, message}` with the commands that move the machine.

  Same options as `record/1`.
  """
  @spec plugins(keyword()) :: {:ok, [String.t()]} | {:error, String.t()}
  def plugins(opts \\ []) do
    {runner, dir} = options(opts)
    with {:ok, top} <- top(runner, dir), do: Plugins.check(top, runner: runner)
  end

  defp project_options(opts) do
    Keyword.put(opts, :dir, Keyword.get_lazy(opts, :project, &Ehos.Dev.root/0))
  end

  # A failure of git is reported, so the check is never skipped for a reason nobody sees.
  defp top(runner, dir), do: git(runner, dir, ["rev-parse", "--show-toplevel"])

  @doc """
  The working tree a hook's command runs in: the session's `cwd`, or the directory the command
  first changes into, as in `cd ../worktree && gh pr create`.

  A command that changes directory in any other way is refused, because the gate would check the
  wrong tree.

      iex> Ehos.Dev.Review.hook_dir(%{"cwd" => "/repo", "tool_input" => %{"command" => "gh pr create"}})
      {:ok, "/repo"}

      iex> Ehos.Dev.Review.hook_dir(%{"cwd" => "/repo", "tool_input" => %{"command" => "cd ../wt && gh pr create"}})
      {:ok, "/wt"}
  """
  @spec hook_dir(map()) :: {:ok, String.t()} | {:error, String.t()}
  def hook_dir(%{"cwd" => cwd, "tool_input" => %{"command" => command}})
      when is_binary(cwd) and is_binary(command) do
    {dir, rest} =
      case Regex.run(
             ~r/^\s*cd\s+(?:--\s+)?(?:"([^"]+)"|'([^']+)'|([^\s;&]+))\s*(?:&&|;)(.*)$/s,
             command,
             capture: :all_but_first
           ) do
        nil ->
          {cwd, command}

        groups ->
          {groups |> Enum.take(3) |> Enum.find(&(&1 != "")) |> Path.expand(cwd),
           List.last(groups)}
      end

    if rest =~ ~r/(^|[\s;&|(])(cd|pushd)\s|\s-C\s/ do
      {:error,
       "cannot tell which working tree this command opens a pull request from; " <>
         "run it as `cd <worktree> && gh pr create ...`"}
    else
      {:ok, dir}
    end
  end

  def hook_dir(_input), do: {:error, "the hook's input has no `cwd` or command"}

  defp decode(json) do
    case Jason.decode(json) do
      {:ok, input} when is_map(input) -> {:ok, input}
      _other -> {:error, "the hook's input is not a JSON object"}
    end
  end

  defp command(%{"tool_input" => %{"command" => command}}) when is_binary(command),
    do: {:ok, command}

  defp command(_input), do: {:error, "the hook's input has no command"}

  # sobelow_skip ["Traversal.FileModule"]
  defp prune(marks) do
    cutoff = System.os_time(:second) - @mark_lifetime_days * 86_400

    marks
    |> File.ls!()
    |> Enum.map(&Path.join(marks, &1))
    |> Enum.filter(&(File.stat!(&1, time: :posix).mtime < cutoff))
    |> Enum.each(&File.rm!/1)
  end

  defp options(opts) do
    {Keyword.get(opts, :runner, CommandRunnerImpl),
     Keyword.get_lazy(opts, :dir, &Ehos.Dev.root/0)}
  end

  defp mark(runner, dir, commit) do
    with {:ok, git_dir} <- common_dir(runner, dir) do
      {:ok, Path.join([git_dir, @marks, commit])}
    end
  end

  defp common_dir(runner, dir),
    do: git(runner, dir, ["rev-parse", "--path-format=absolute", "--git-common-dir"])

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

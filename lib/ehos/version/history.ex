defmodule Ehos.Version.History do
  @moduledoc """
  What a checkout's git history says about earlier releases, as `mix ehos.release.file` reads it
  to write a release's `migrates` (D-92, `docs/releases.md`): the tags before a commit, and whether
  a path changed between two commits.

  It runs `git`, a way out of EHOS: the task's test expects `Ehos.Version.HistoryMock`. The
  implementation is chosen at compile time with `config :ehos, Ehos.Version.History, impl: …`.
  Only CI's release job runs the task; it stays in the product's `lib/`, since what it writes is
  `Ehos.Version.release/1`, which the developer tools cannot call.
  """

  @doc """
  The `v*` tags in `commit`'s history in the checkout at `repository`, those on `commit` itself
  excepted, or git's output when it fails.
  """
  @callback tags_before(repository :: Path.t(), commit :: String.t()) ::
              {:ok, [String.t()]} | {:error, String.t()}

  @doc """
  Whether anything under `path` differs between the commits `from` and `to` in the checkout at
  `repository`, or git's output when it fails.
  """
  @callback changed?(
              repository :: Path.t(),
              from :: String.t(),
              to :: String.t(),
              path :: Path.t()
            ) ::
              {:ok, boolean()} | {:error, String.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Version.HistoryImpl do
  @moduledoc """
  A checkout's history, as `git` reads it. git runs in the C locale, so the output an error
  carries is git's English on every machine.
  """

  @behaviour Ehos.Version.History

  @impl true
  def tags_before(repository, commit) do
    args = ["-C", repository, "tag", "--list", "v*", "--merged", commit, "--no-contains", commit]

    case git(args) do
      {output, 0} -> {:ok, String.split(output, "\n", trim: true)}
      {output, _status} -> {:error, output}
    end
  end

  @impl true
  def changed?(repository, from, to, path) do
    args = ["-C", repository, "diff", "--quiet", from, to, "--", path]

    case git(args) do
      {_output, 0} -> {:ok, false}
      {_output, 1} -> {:ok, true}
      {output, _status} -> {:error, output}
    end
  end

  # LC_ALL wins over LANG and every other LC_* that the caller's environment sets.
  defp git(args), do: System.cmd("git", args, stderr_to_stdout: true, env: [{"LC_ALL", "C"}])
end

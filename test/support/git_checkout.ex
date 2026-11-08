defmodule Ehos.GitCheckout do
  @moduledoc """
  A git checkout of a test's own, in its `tmp_dir`, as the release job's checkout is: the tests of
  `mix ehos.release.file` and `Ehos.Version.HistoryImpl` make commits and tags in it.
  """

  @doc "Makes an empty checkout at `repository`."
  @spec init!(Path.t()) :: Path.t()
  def init!(repository) do
    File.mkdir_p!(repository)
    _ = git!(repository, ["init", "--quiet"])
    repository
  end

  @doc "Writes `files`, each path to its body, commits them, and answers the commit."
  @spec commit!(Path.t(), %{Path.t() => iodata()}) :: String.t()
  def commit!(repository, files) do
    for {path, body} <- files do
      path = Path.join(repository, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, body)
    end

    _ = git!(repository, ["add", "--all"])
    _ = git!(repository, ["commit", "--quiet", "--allow-empty", "--message", "a change"])
    git!(repository, ["rev-parse", "HEAD"])
  end

  @doc """
  Runs git in `repository` and answers its output, trimmed. The user's own git configuration is
  left out: no signing, no hooks, a fixed author.
  """
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(repository, args) do
    config = [
      "-c",
      "user.name=EHOS",
      "-c",
      "user.email=ehos@example.com",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "tag.gpgsign=false",
      "-c",
      "core.hooksPath=/dev/null"
    ]

    {output, 0} = System.cmd("git", ["-C", repository | config ++ args], stderr_to_stdout: true)
    String.trim(output)
  end
end

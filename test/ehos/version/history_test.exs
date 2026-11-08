defmodule Ehos.Version.HistoryTest do
  # `Ehos.Version.HistoryImpl` against a checkout of its own, made with git in the test's
  # directory, as the release job's checkout is.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Version.HistoryImpl, behaviour: Ehos.Version.History

  @moduletag evidence: "D-92"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    repository = Path.join(dir, "repository")
    File.mkdir_p!(repository)
    git!(repository, ["init", "--quiet"])
    %{repository: repository, first: commit!(repository, %{"notes.txt" => "a start\n"})}
  end

  test "lists the version tags in a commit's history, those on the commit itself excepted",
       %{repository: repository, first: first} do
    git!(repository, ["tag", "v0.1.0", first])
    git!(repository, ["tag", "other", first])
    second = commit!(repository, %{"notes.txt" => "a change\n"})
    git!(repository, ["tag", "v0.2.0", second])
    git!(repository, ["tag", "v0.2.1", second])
    commit!(repository, %{"notes.txt" => "a later change\n"})
    git!(repository, ["tag", "v0.3.0"])

    assert tags_before(repository, second) == {:ok, ["v0.1.0"]}
    assert tags_before(repository, first) == {:ok, []}
  end

  test "says whether a path changed between two commits",
       %{repository: repository, first: first} do
    elsewhere = commit!(repository, %{"notes.txt" => "a change elsewhere\n"})
    migration = commit!(repository, %{"priv/repo/migrations/20261012_add.exs" => "# up\n"})

    assert changed?(repository, first, elsewhere, "priv/repo/migrations") == {:ok, false}
    assert changed?(repository, first, migration, "priv/repo/migrations") == {:ok, true}
    assert changed?(repository, elsewhere, migration, "notes.txt") == {:ok, false}
  end

  test "answers git's output when git fails", %{repository: repository, first: first} do
    assert {:error, output} = tags_before(repository, String.duplicate("0", 40))
    # Its words differ between git's versions.
    assert output =~ ~r/must point to a commit|malformed object name/

    assert {:error, output} = changed?(repository, "v9.9.9", first, "priv/repo/migrations")
    assert output =~ "v9.9.9"
  end

  defp commit!(repository, files) do
    for {path, body} <- files do
      path = Path.join(repository, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, body)
    end

    git!(repository, ["add", "--all"])
    git!(repository, ["commit", "--quiet", "--message", "a change"])
    git!(repository, ["rev-parse", "HEAD"])
  end

  # The user's own git configuration is left out: no signing, no hooks, a fixed author.
  defp git!(repository, args) do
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

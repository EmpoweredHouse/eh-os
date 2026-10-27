defmodule Ehos.Deployments.SourceCompareTest do
  # D-146 (#1012): GitHub's comparison of two deployments is built from the repository and the
  # commit GitHub's token named for each, never from what a person or a run stated.
  use ExUnit.Case, async: true

  alias Ehos.Deployments.Source

  @moduletag evidence: "D-146"

  @from String.duplicate("a", 40)
  @to String.duplicate("b", 40)

  defp run(repository, commit),
    do: %{
      "kind" => "github_run",
      "repository" => repository,
      "ref" => "refs/heads/main",
      "commit" => commit,
      "run_id" => 7,
      "run_attempt" => 1
    }

  defp stated(commit), do: %{"kind" => "stated", "commit" => commit, "stated_by" => "a@b.c"}

  test "links two commits GitHub's token named of one repository" do
    assert Source.compare(run("acme/office", @from), run("acme/office", @to)) ==
             {:ok, "https://github.com/acme/office/compare/#{@from}...#{@to}"}
  end

  test "encodes each part of the repository's path" do
    assert {:ok, "https://github.com/ac%20me/off%3Fice/compare/" <> _commits} =
             Source.compare(run("ac me/off?ice", @from), run("ac me/off?ice", @to))
  end

  test "makes no link from a stated commit, and says which side lacks one" do
    assert Source.compare(stated(@from), run("acme/office", @to)) == {:error, [:from]}
    assert Source.compare(run("acme/office", @from), stated(@to)) == {:error, [:to]}
    assert Source.compare(nil, nil) == {:error, [:from, :to]}
  end

  test "makes no link between two repositories" do
    assert Source.compare(run("acme/office", @from), run("acme/ledger", @to)) ==
             {:error, [:repository]}
  end

  test "makes no link from a token's commit or repository outside their form" do
    assert Source.compare(run("acme/office", "a1b2c3"), run("acme/office", @to)) ==
             {:error, [:from]}

    assert Source.compare(run("acme/office/x", @from), run("acme/office/x", @to)) ==
             {:error, [:from, :to]}

    assert Source.compare(run("acme/office", @from), run("acme/office", nil)) == {:error, [:to]}
  end
end

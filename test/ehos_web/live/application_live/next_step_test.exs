defmodule EhosWeb.ApplicationLive.NextStepTest do
  # #2779: the newest build that is not of a pull request, and the one step that takes it further,
  # from the rows of the list of versions and the promotions' overview.
  use ExUnit.Case, async: true

  alias EhosWeb.ApplicationLive.NextStep

  @staging %{id: "staging-id", name: "staging"}
  @production %{id: "production-id", name: "production"}

  defp row(id, opts \\ []) do
    %{
      id: "build-#{id}",
      build: %{id: id, ref: Keyword.get(opts, :ref, "refs/heads/main")},
      lines: Keyword.get(opts, :lines, []),
      production: Keyword.get(opts, :production, [])
    }
  end

  defp candidate(id, environment),
    do: %{deployment: %{id: id}, environment: %{name: environment}}

  defp overview(opts \\ []) do
    known = Keyword.get(opts, :known, true)

    %{
      production: [@staging, @production],
      way: %{@staging.id => %{known: known}, @production.id => %{known: known}},
      waiting: Keyword.get(opts, :waiting, [])
    }
  end

  defp step(rows, overview, opts \\ []) do
    NextStep.step(rows, overview,
      targets: Keyword.get(opts, :targets, []),
      promotable: Keyword.get(opts, :promotable, [@staging, @production])
    )
  end

  test "a build that runs nowhere is deployed, when the reader may deploy one" do
    newest = row("b2")

    assert step([newest, row("b1")], overview()) == {:deploy, newest}
    assert step([newest], overview(), targets: :none) == nil
  end

  test "where the reader may deploy is read only when the build runs nowhere" do
    running = row("b2", lines: [{:deploying, "office-try"}])
    refuse = fn -> flunk("read where to deploy") end

    assert step([running], overview(), targets: refuse) == {:starting, running, "office-try"}
    assert step([row("b2")], overview(), targets: fn -> [] end) == {:deploy, row("b2")}
  end

  test "a build of a pull request is not the newest: it goes to its own preview" do
    branch = row("b1")
    rows = [row("b2", ref: "refs/pull/93/merge"), branch]

    assert step(rows, overview()) == {:deploy, branch}
    assert step([row("b2", ref: "refs/pull/93/merge")], overview()) == nil
  end

  test "a candidate is promoted to the first production environment that does not run it" do
    try = candidate("d1", "office-try")

    newest =
      row("b2",
        lines: [{:candidate, "office-try", try}],
        production: [{:in_production, @staging}]
      )

    assert step([newest], overview()) == {:promote, newest, try, @production}
  end

  test "a candidate the reader may not promote anywhere behind is said, with no action" do
    try = candidate("d1", "office-try")
    newest = row("b2", lines: [{:candidate, "office-try", try}])

    assert step([newest], overview(), promotable: []) == {:candidate, newest, "office-try"}
  end

  test "a promotion of its candidate that waits leads to its review; a stale one does not" do
    try = candidate("d1", "office-try")
    newest = row("b2", lines: [{:candidate, "office-try", try}])
    waiting = %{promotion: %{candidate_id: "d1", environment_id: @production.id}, stale: false}

    assert step([newest], overview(waiting: [waiting])) ==
             {:waits, newest, waiting, @production}

    stale = %{waiting | stale: true}
    assert {:promote, ^newest, ^try, @staging} = step([newest], overview(waiting: [stale]))
  end

  test "an approved promotion says where it starts" do
    newest = row("b2", production: [{:approved, @production, %{}}])

    assert step([newest], overview()) == {:approved, newest, @production}
  end

  test "nothing when every production environment runs the newest build" do
    newest = row("b2", production: [{:in_production, @staging}, {:in_production, @production}])

    assert step([newest], overview()) == nil
  end

  test "an environment whose state the reader may not know is not counted as behind" do
    try = candidate("d1", "office-try")
    newest = row("b2", lines: [{:candidate, "office-try", try}])

    assert step([newest], overview(known: false)) == nil
  end
end

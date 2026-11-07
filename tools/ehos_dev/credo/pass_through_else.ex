defmodule Ehos.Dev.Credo.PassThroughElse do
  @moduledoc """
  Fails a `with … else` whose every clause hands its value on unchanged (#1363).

  Such an `else` hides which step failed and says what a `with` without one says, with one
  difference: a value that no clause matches raises `WithClauseError` today, and is returned once
  the `else` goes. Rule 5 of `ehos-dev:elixir` takes that: each step answers its own failure, and
  the function's `@spec` says what it returns. Where the `else` was the only thing standing between
  an unexpected value and the caller, the step that can return it is fixed instead.

  A clause that passes a value on beside clauses that translate one stays: there the `else` is
  needed, and removing the clause would turn a value it returned into a `WithClauseError`.
  """

  use Credo.Check,
    category: :refactor,
    base_priority: :high,
    explanations: [
      check: """
      A `with` returns the value of the first step that does not match. An `else` whose clauses
      only return what they matched hides which step failed:

          with {:ok, item} <- fetch(id),
               :ok <- authorize(item, actor) do
            {:ok, item}
          else
            {:error, reason} -> {:error, reason}
          end

      Leave the `else` out. Check first what each step can return: a value no clause matched
      raised `WithClauseError`, and without the `else` it goes back to the caller.
      """
    ]

  @doc false
  @impl Credo.Check
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    {_ast, issues} =
      source_file
      |> SourceFile.ast()
      |> Macro.prewalk([], &collect(&1, &2, issue_meta))

    Enum.reverse(issues)
  end

  defp collect({:with, meta, args} = ast, issues, issue_meta) when is_list(args) do
    if pass_through_else?(List.last(args)),
      do: {ast, [issue_for(issue_meta, meta) | issues]},
      else: {ast, issues}
  end

  defp collect(ast, issues, _issue_meta), do: {ast, issues}

  defp pass_through_else?(options) when is_list(options) do
    case Keyword.get(options, :else) do
      [_ | _] = clauses -> Enum.all?(clauses, &passes_on?/1)
      _none -> false
    end
  end

  defp pass_through_else?(_last_step), do: false

  defp passes_on?({:->, _meta, [[pattern], body]}), do: returns?(unguarded(pattern), body)
  defp passes_on?(_clause), do: false

  defp unguarded({:when, _meta, [pattern, _guard]}), do: pattern
  defp unguarded(pattern), do: pattern

  defp returns?({:=, _meta, [left, right]}, body),
    do: returns?(left, body) or returns?(right, body)

  defp returns?(pattern, body), do: same?(pattern, body)

  defp same?(left, right),
    do: Credo.Code.remove_metadata(left) == Credo.Code.remove_metadata(right)

  defp issue_for(issue_meta, meta) do
    format_issue(issue_meta,
      message:
        "`with … else` whose clauses only pass the value on: leave the `else` out, once no step " <>
          "can return a value that no clause matched.",
      trigger: "with",
      line_no: meta[:line]
    )
  end
end

defmodule Ehos.Dev.Credo.PassThroughElse do
  @moduledoc """
  Fails a `with … else` whose every clause hands its value on unchanged (#1363).

  Such an `else` says nothing a `with` without one does not, and hides which step failed. A clause
  that passes a value on beside clauses that translate one stays: once an `else` exists, a value no
  clause matches raises `WithClauseError`, so that clause is not redundant.
  """

  use Credo.Check,
    category: :refactor,
    base_priority: :high,
    explanations: [
      check: """
      A `with` returns the value of the first step that does not match. An `else` whose clauses
      only return what they matched does the same, in more lines:

          with {:ok, item} <- fetch(id),
               :ok <- authorize(item, actor) do
            {:ok, item}
          else
            {:error, reason} -> {:error, reason}
          end

      Leave the `else` out.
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

  defp passes_on?({:->, _meta, [[{:=, _match, [left, right]}], body]}),
    do: same?(left, body) or same?(right, body)

  defp passes_on?({:->, _meta, [[pattern], body]}), do: same?(pattern, body)
  defp passes_on?(_clause), do: false

  defp same?(left, right), do: without_meta(left) == without_meta(right)

  defp without_meta(ast), do: Macro.prewalk(ast, &Macro.update_meta(&1, fn _meta -> [] end))

  defp issue_for(issue_meta, meta) do
    format_issue(issue_meta,
      message: "`with … else` whose clauses only pass the value on: leave the `else` out.",
      trigger: "with",
      line_no: meta[:line]
    )
  end
end

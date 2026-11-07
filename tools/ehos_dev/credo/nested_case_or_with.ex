defmodule Ehos.Dev.Credo.NestedCaseOrWith do
  @moduledoc """
  Fails a `case` or `with` inside another `case` or `with` of the same function body (#1363).

  Credo's `Refactor.Nesting` counts `if`, `fn` and `for` too, so at a depth of one it fails an
  `if` inside a branch or a `case` inside `Enum.map/2`, and at two it lets a `case` inside a
  `case` through. This check counts only what rule 5 of `ehos-dev:elixir` names. An anonymous
  function starts a new body: a `case` inside `fn` inside a `case` is not nested.
  """

  use Credo.Check,
    category: :refactor,
    base_priority: :high,
    explanations: [
      check: """
      A `case` or `with` inside another one makes the reader hold two decisions at once. Move the
      inner one into a private function named for what it decides, or into multi-clause heads:

          case fetch(id) do
            {:ok, item} -> authorized(item, actor)
            error -> error
          end

          defp authorized(item, actor) do
            case authorize(item, actor) do
              :ok -> {:ok, item}
              error -> error
            end
          end
      """
    ]

  @blocks [:case, :with]

  @doc false
  @impl Credo.Check
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    {_ast, %{issues: issues}} =
      source_file
      |> SourceFile.ast()
      |> Macro.traverse(%{around: [], issues: []}, &enter(&1, &2, issue_meta), &leave/2)

    Enum.reverse(issues)
  end

  defp enter({:fn, _meta, _clauses} = ast, acc, _issue_meta),
    do: {ast, %{acc | around: [:fn | acc.around]}}

  defp enter({block, meta, args} = ast, acc, issue_meta) when block in @blocks and is_list(args) do
    issues =
      if inside_block?(acc.around),
        do: [issue_for(issue_meta, block, meta) | acc.issues],
        else: acc.issues

    {ast, %{acc | around: [block | acc.around], issues: issues}}
  end

  defp enter(ast, acc, _issue_meta), do: {ast, acc}

  defp leave({:fn, _meta, _clauses} = ast, acc), do: {ast, %{acc | around: tl(acc.around)}}

  defp leave({block, _meta, args} = ast, acc) when block in @blocks and is_list(args),
    do: {ast, %{acc | around: tl(acc.around)}}

  defp leave(ast, acc), do: {ast, acc}

  defp inside_block?([block | _around]) when block in @blocks, do: true
  defp inside_block?(_around), do: false

  defp issue_for(issue_meta, block, meta) do
    format_issue(issue_meta,
      message:
        "`#{block}` inside another `case` or `with`: move it into a function named for what it decides.",
      trigger: Atom.to_string(block),
      line_no: meta[:line]
    )
  end
end

defmodule Ehos.Dev.Credo.NestedCaseOrWith do
  @moduledoc """
  Fails a `case` or `with` inside another `case` or `with` of the same function body (#1363).

  Credo's `Refactor.Nesting` counts `if`, `fn` and `for` too, so at a depth of one it fails an
  `if` inside a branch or a `case` inside `Enum.map/2`, and at two it lets a `case` inside a
  `case` through. This check counts only what rule 5 of `ehos-dev:elixir` names. A module, a
  `def`, a `defp`, a macro, a `quote` and an anonymous function each start a new body: a `case`
  inside `fn` inside a `case` is not nested. An `unquote` inside a `quote` goes back to the body
  around the `quote`.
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
  @bodies [:fn, :defmodule, :def, :defp, :defmacro, :defmacrop, :quote]
  @unquotes [:unquote, :unquote_splicing]
  @openers @bodies ++ @unquotes
  @scopes @openers ++ @blocks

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

  defp enter({body, _meta, args} = ast, acc, _issue_meta)
       when body in @openers and is_list(args),
       do: {ast, %{acc | around: [body | acc.around]}}

  defp enter({block, meta, args} = ast, acc, issue_meta)
       when block in @blocks and is_list(args) do
    issues =
      if inside_block?(acc.around),
        do: [issue_for(issue_meta, block, meta) | acc.issues],
        else: acc.issues

    {ast, %{acc | around: [block | acc.around], issues: issues}}
  end

  defp enter(ast, acc, _issue_meta), do: {ast, acc}

  defp leave({op, _meta, args} = ast, acc) when op in @scopes and is_list(args),
    do: {ast, %{acc | around: tl(acc.around)}}

  defp leave(ast, acc), do: {ast, acc}

  defp inside_block?([block | _around]) when block in @blocks, do: true

  defp inside_block?([unquote, :quote | around]) when unquote in @unquotes,
    do: inside_block?(around)

  defp inside_block?([unquote | around]) when unquote in @unquotes, do: inside_block?(around)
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

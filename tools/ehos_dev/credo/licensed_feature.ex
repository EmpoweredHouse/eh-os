defmodule Ehos.Dev.Credo.LicensedFeature do
  @moduledoc """
  Holds the one way to check an Enterprise feature (D-247): `Ehos.Licensing.require/1`,
  `Ehos.Licensing.enabled?/1` and the `feature` of `<.enterprise_off>` take only a direct call of a
  function of `Ehos.Licensing.Features`, and no code outside `Ehos.Licensing` builds an
  `Ehos.Licensing.Feature`.

  A variable, a pipe or a capture hides which feature a place checks, and `mix
  ehos.gen.licensing_places` lists each place by the call it finds. Boundary refuses a struct of
  `Ehos.Licensing.Feature` written outside `Ehos.Licensing`, since the module is not exported, but
  not one built with `struct/2`, `struct!/2` or a map's `__struct__`: this check refuses those too.

  The check follows each module's `alias` lines to read a name, and reads `<.enterprise_off>`
  inside `~H`. `.credo.exs` leaves the tests out: their example feature is not a function of
  `Ehos.Licensing.Features`.
  """

  use Credo.Check,
    category: :warning,
    base_priority: :high,
    explanations: [
      check: """
      An Enterprise feature is asked for in one way only, so that each place that checks the
      license is listed in docs/licensing.md and seen in review:

          Licensing.require(Features.idp_sign_in())
          Licensing.enabled?(Features.idp_sign_in())
          <.enterprise_off feature={Features.idp_sign_in()} />

      Pass the call itself, never a variable, a pipe or a capture, and never build an
      `Ehos.Licensing.Feature` outside `Ehos.Licensing`.
      """
    ]

  @licensing [:Ehos, :Licensing]
  @features [:Ehos, :Licensing, :Features]
  @feature [:Ehos, :Licensing, :Feature]
  @checks [:require, :enabled?]
  @tag ~r/<\.enterprise_off(?![\w-])[^>]*>/s
  @attribute ~r/\bfeature=\{\s*([^{}]*?)\s*\}/
  @direct ~r/\A(Ehos\.)?(Licensing\.)?Features\.[a-z][a-z0-9_]*\(\)\z/

  @doc false
  @impl Credo.Check
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    acc = %{stack: [%{module: [], aliases: %{}}], issues: [], meta: issue_meta}

    {_ast, %{issues: issues}} =
      source_file |> SourceFile.ast() |> Macro.traverse(acc, &enter/2, &leave/2)

    Enum.reverse(issues)
  end

  defp enter({:defmodule, _meta, [{:__aliases__, _, names}, _body]} = ast, acc) do
    [top | _] = acc.stack
    {ast, %{acc | stack: [%{top | module: top.module ++ names} | acc.stack]}}
  end

  defp enter({:alias, _meta, [_ | _] = args} = ast, acc),
    do: {ast, update_in(acc.stack, fn [top | rest] -> [aliased(top, args) | rest] end)}

  defp enter({{:., _, [{:__aliases__, _, names}, fun]}, meta, args} = ast, acc)
       when fun in @checks do
    [top | _] = acc.stack

    if expand(names, top) == @licensing and not direct?(args, top),
      do: {ast, issue(acc, meta, Atom.to_string(fun), "#{fun}/1")},
      else: {ast, acc}
  end

  defp enter({:sigil_H, meta, [{:<<>>, _, parts}, _modifiers]} = ast, acc) do
    first = if meta[:delimiter] == ~s("""), do: meta[:line] + 1, else: meta[:line]
    content = parts |> Enum.filter(&is_binary/1) |> Enum.join()

    {ast, Enum.reduce(stopped_tags(content, first), acc, &tag_issue/2)}
  end

  defp enter({:%, meta, [{:__aliases__, _, names}, _fields]} = ast, acc),
    do: {ast, built(acc, meta, names)}

  defp enter({fun, meta, [{:__aliases__, _, names} | _]} = ast, acc)
       when fun in [:struct, :struct!],
       do: {ast, built(acc, meta, names)}

  defp enter(
         {{:., _, [{:__aliases__, _, [:Kernel]}, fun]}, meta, [{:__aliases__, _, names} | _]} =
           ast,
         acc
       )
       when fun in [:struct, :struct!],
       do: {ast, built(acc, meta, names)}

  defp enter({:%{}, meta, fields} = ast, acc) when is_list(fields) do
    case List.keyfind(fields, :__struct__, 0) do
      {:__struct__, {:__aliases__, _, names}} -> {ast, built(acc, meta, names)}
      _other -> {ast, acc}
    end
  end

  defp enter(ast, acc), do: {ast, acc}

  defp leave({:defmodule, _meta, [{:__aliases__, _, _names}, _body]} = ast, acc),
    do: {ast, %{acc | stack: tl(acc.stack)}}

  defp leave(ast, acc), do: {ast, acc}

  # `alias A.B`, `alias A.B, as: C` and `alias A.{B, C}`, for the module they are written in.
  defp aliased(top, [{:__aliases__, _, names}]), do: put_alias(top, List.last(names), names)

  defp aliased(top, [{:__aliases__, _, names}, opts]) when is_list(opts) do
    case Keyword.get(opts, :as) do
      {:__aliases__, _, [as]} -> put_alias(top, as, names)
      _none -> put_alias(top, List.last(names), names)
    end
  end

  defp aliased(top, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, children}]) do
    Enum.reduce(children, top, fn
      {:__aliases__, _, names}, top -> put_alias(top, List.last(names), base ++ names)
      _other, top -> top
    end)
  end

  defp aliased(top, _args), do: top

  defp put_alias(top, short, names) when is_atom(short),
    do: %{top | aliases: Map.put(top.aliases, short, expand(names, top))}

  defp put_alias(top, _short, _names), do: top

  defp expand([first | rest] = names, top) when is_atom(first) do
    case Map.fetch(top.aliases, first) do
      {:ok, full} -> full ++ rest
      :error -> names
    end
  end

  defp expand(names, _top), do: names

  defp direct?([{{:., _, [{:__aliases__, _, names}, name]}, _, []}], top) when is_atom(name),
    do: expand(names, top) == @features

  defp direct?(_args, _top), do: false

  defp built(acc, meta, names) do
    [top | _] = acc.stack

    if expand(names, top) == @feature and Enum.take(top.module, 2) != @licensing,
      do: issue(acc, meta, "Ehos.Licensing.Feature", :struct),
      else: acc
  end

  # Each `<.enterprise_off>` whose `feature` is not a direct call, with its line.
  defp stopped_tags(content, first) do
    for [{start, length}] <- Regex.scan(@tag, content, return: :index),
        tag = binary_part(content, start, length),
        not direct_attribute?(tag) do
      first + (content |> binary_part(0, start) |> String.split("\n") |> length()) - 1
    end
  end

  defp direct_attribute?(tag) do
    case Regex.run(@attribute, tag, capture: :all_but_first) do
      [expression] -> Regex.match?(@direct, expression)
      nil -> false
    end
  end

  defp tag_issue(line, acc), do: issue(acc, [line: line], "<.enterprise_off", "feature")

  defp issue(acc, meta, trigger, :struct) do
    add(acc, meta, trigger, """
    an Ehos.Licensing.Feature built outside Ehos.Licensing: call a function of \
    Ehos.Licensing.Features instead.\
    """)
  end

  defp issue(acc, meta, trigger, what) do
    add(acc, meta, trigger, """
    #{what} of a feature that is not a direct call of Ehos.Licensing.Features: \
    write the call itself, as Features.idp_sign_in().\
    """)
  end

  defp add(acc, meta, trigger, message) do
    issue = format_issue(acc.meta, message: message, trigger: trigger, line_no: meta[:line])
    %{acc | issues: [issue | acc.issues]}
  end
end

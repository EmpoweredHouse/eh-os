defmodule Ehos.Dev.Credo.LicensedFeature do
  @moduledoc """
  Holds the one way to check an Enterprise feature (D-247): `Ehos.Licensing.require/1`,
  `Ehos.Licensing.enabled?/1` and the `feature` of `<.enterprise_off>` take only a direct call of a
  function of `Ehos.Licensing.Features`, and no code outside `Ehos.Licensing` builds an
  `Ehos.Licensing.Feature`.

  A variable, a pipe or a capture hides which feature a place checks, and `mix
  ehos.gen.licensing_places` lists each place by the call it finds. So the check also refuses an
  `import` of `Ehos.Licensing`, its `apply/3`, and `Ehos.Licensing.Features.all/0` outside
  `Ehos.Licensing`. Boundary refuses a struct of `Ehos.Licensing.Feature` written outside
  `Ehos.Licensing`, since the module is not exported, but not one built with `struct/2`,
  `struct!/2`, a map's `__struct__`, or an update of a feature: this check refuses those too.

  The check follows each module's `alias` lines to read a name, and reads `<.enterprise_off>`
  inside `~H` (`Ehos.Dev.EnterpriseOff`); `mix ehos.gen.licensing_places` reads the
  `.heex` files, which Credo does not. A call on a module held in a variable is not read: review
  sees it. `.credo.exs` leaves the tests out: their example feature is not a function of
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
  # The functions of Map that answer a map made from the one they are given.
  @map_writes [:put, :put_new, :replace, :replace!, :merge, :update, :update!, :delete, :drop]
  @by_name "call Licensing.require/1 or Licensing.enabled?/1 by name."
  @name_one "call the function of the feature itself, as Features.idp_sign_in()."

  alias Ehos.Dev.EnterpriseOff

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

  defp enter({{:., _, [module, fun]}, meta, args} = ast, acc) when fun in @checks do
    [top | _] = acc.stack

    if licensing?(module, top) and not direct?(args, top),
      do: {ast, issue(acc, meta, Atom.to_string(fun), "#{fun}/1")},
      else: {ast, acc}
  end

  # Features.all/0 hands out every feature with no call that names one.
  defp enter({{:., _, [{:__aliases__, _, names}, :all]}, meta, _args} = ast, acc) do
    [top | _] = acc.stack

    if expand(names, top) == @features and not inside_licensing?(top),
      do: {ast, add(acc, meta, "all", "Features.all/0 outside Ehos.Licensing: #{@name_one}")},
      else: {ast, acc}
  end

  # A local call after `import Ehos.Licensing` is not seen as a check.
  defp enter({:import, meta, [module | _]} = ast, acc) do
    [top | _] = acc.stack

    if licensing?(module, top),
      do: {ast, add(acc, meta, "import", "an import of Ehos.Licensing: #{@by_name}")},
      else: {ast, acc}
  end

  defp enter({:apply, meta, [module | _]} = ast, acc), do: {ast, applied(acc, meta, module)}

  defp enter({{:., _, [{:__aliases__, _, [:Kernel]}, :apply]}, meta, [module | _]} = ast, acc),
    do: {ast, applied(acc, meta, module)}

  defp enter({:sigil_H, meta, [{:<<>>, _, parts}, _modifiers]} = ast, acc) do
    first = if meta[:delimiter] == ~s("""), do: meta[:line] + 1, else: meta[:line]
    content = parts |> Enum.filter(&is_binary/1) |> Enum.join()

    {ast, Enum.reduce(EnterpriseOff.refused_lines(content, first), acc, &tag_issue/2)}
  end

  # A struct update of a feature, or a Map function on one, makes another.
  defp enter({:%{}, meta, [{:|, _, [base, _fields]}]} = ast, acc),
    do: {ast, updated(acc, meta, base)}

  defp enter({{:., _, [{:__aliases__, _, [:Map]}, fun]}, meta, [base | _]} = ast, acc)
       when fun in @map_writes,
       do: {ast, updated(acc, meta, base)}

  defp enter({:|>, meta, [base, {{:., _, [{:__aliases__, _, [:Map]}, fun]}, _, _}]} = ast, acc)
       when fun in @map_writes,
       do: {ast, updated(acc, meta, base)}

  defp enter({fun, meta, [{{:., _, _}, _, []} = base | _]} = ast, acc)
       when fun in [:struct, :struct!],
       do: {ast, updated(acc, meta, base)}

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

  defp direct?([argument], top), do: feature_call?(argument, top)
  defp direct?(_args, _top), do: false

  defp feature_call?({{:., _, [{:__aliases__, _, names}, name]}, _, []}, top) when is_atom(name),
    do: expand(names, top) == @features

  defp feature_call?(_ast, _top), do: false

  # `Ehos.Licensing` through an alias, or written as an atom.
  defp licensing?({:__aliases__, _, names}, top), do: expand(names, top) == @licensing
  defp licensing?(module, _top), do: module == Ehos.Licensing

  defp inside_licensing?(top), do: Enum.take(top.module, 2) == @licensing

  defp applied(acc, meta, module) do
    [top | _] = acc.stack

    if licensing?(module, top),
      do: add(acc, meta, "apply", "apply/3 of Ehos.Licensing: #{@by_name}"),
      else: acc
  end

  defp updated(acc, meta, base) do
    [top | _] = acc.stack

    if feature_call?(base, top) and not inside_licensing?(top),
      do: issue(acc, meta, "Ehos.Licensing.Feature", :struct),
      else: acc
  end

  defp built(acc, meta, names) do
    [top | _] = acc.stack

    if expand(names, top) == @feature and not inside_licensing?(top),
      do: issue(acc, meta, "Ehos.Licensing.Feature", :struct),
      else: acc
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

defmodule Ehos.Dev.Credo.LicensedFeature do
  @moduledoc """
  Holds the one way to check an Enterprise feature (D-247): `Ehos.Licensing.require/1`,
  `Ehos.Licensing.enabled?/1`, `Ehos.Licensing.off/1` and the `feature` of `<.enterprise_off>`
  take only a direct call of a function of `Ehos.Licensing.Features`, and no code outside
  `Ehos.Licensing` builds an `Ehos.Licensing.Feature`. Only `enterprise_off/1` in
  `EhosWeb.LicenseComponents` passes `off/1` the feature its tag was given.

  A variable, a pipe or a capture hides which feature a place checks, and `mix
  ehos.gen.licensing_places` lists each place by the call it finds. So outside `Ehos.Licensing`
  the check refuses any reference to `Ehos.Licensing` other than a call of one of its functions by
  name, through an alias or not: an `import`, `require`, `defdelegate`, `apply/3`,
  `Function.capture/3`, `__info__/1`, `module_info/1` and the module passed as a value. It refuses
  `Ehos.Licensing.Features` passed as a value, its `all/0`, `__info__/1` and `module_info/1`,
  which reach a feature by a name made at run time, and an `import` of it. It refuses any reference
  to `Ehos.Licensing.Feature`, so a feature is not built with `struct/2`, a map's `__struct__` or
  `Map.put/3`, and an update of a feature, piped or not; a check called on a module that a call
  answers, as `Module.concat/1` does, captured or not; and `enterprise_off` called as a function
  or named to `apply/3` or `Function.capture/3`, outside `EhosWeb.LicenseComponents`. A
  `__struct__` key alone is not refused: a pattern that reads the module of any struct uses it.

  The check reads each `alias` in its lexical scope: a module, a function, an anonymous function,
  a clause, a `quote` and a block of `if`, `case`, `for` or `try`, and the name a nested module
  takes in the scope around it. A name from the root, `Elixir.A`, is `A`, whatever alias `A` has.
  It reads `<.enterprise_off>`
  inside `~H` (`Ehos.Dev.EnterpriseOff`), from the text alone; `mix ehos.gen.licensing_places`
  reads the `.heex` files, which Credo does not. A call on a module held in a variable, and a
  module name built from a string, are not read: review sees them. `.credo.exs` leaves the tests
  out: their example feature is not a function of `Ehos.Licensing.Features`.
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
      `Ehos.Licensing.Feature` outside `Ehos.Licensing`. `Licensing.off/1`, which reads why a
      feature is off, takes the same call; `<.enterprise_off>` calls it for its tag.
      """
    ]

  @licensing [:Ehos, :Licensing]
  @features [:Ehos, :Licensing, :Features]
  @feature [:Ehos, :Licensing, :Feature]
  @components [:EhosWeb, :LicenseComponents]
  # As atoms, built from the names so this module does not refer to them itself.
  @modules %{
    Module.concat(@licensing) => @licensing,
    Module.concat(@features) => @features,
    Module.concat(@feature) => @feature
  }
  @definitions [:def, :defp, :defmacro, :defmacrop]
  # The forms and blocks whose body ends the aliases made in it, as Elixir's lexical scope does.
  @scopes [:fn, :->, :quote]
  @blocks [:do, :else, :after, :rescue, :catch]
  @reflection [:__info__, :module_info]
  @capturing [:apply, :capture]
  @checks [:require, :enabled?, :off]
  # The functions of Map that answer a map made from the one they are given.
  @map_writes [:put, :put_new, :replace, :replace!, :merge, :update, :update!, :delete, :drop]
  @by_name "call Licensing.require/1, Licensing.enabled?/1, Licensing.off/1 or the function you need by name."
  @name_one "call the function of the feature itself, as Features.idp_sign_in()."
  @as_tag "write it as a tag, <.enterprise_off feature={Features.idp_sign_in()} />."

  alias Ehos.Dev.EnterpriseOff

  @doc false
  @impl Credo.Check
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    frame = %{module: [], function: nil, aliases: %{}}
    acc = %{stack: [frame], issues: [], meta: issue_meta, lines: [1]}

    {_ast, %{issues: issues}} =
      source_file |> SourceFile.ast() |> Macro.traverse(acc, &enter/2, &leave/2)

    Enum.reverse(issues)
  end

  # An atom carries no line, so the line of the node around it names it: each node pushes its
  # line, or its parent's, and pops it when it is left.
  defp enter({_form, meta, _args} = ast, acc) when is_list(meta),
    do: visit(ast, scope(ast, %{acc | lines: [meta[:line] || hd(acc.lines) | acc.lines]}))

  defp enter(ast, acc), do: visit(ast, scope(ast, %{acc | lines: [hd(acc.lines) | acc.lines]}))

  # A function, an anonymous function, a clause, a `quote` and a block of `if`, `case`, `for` or
  # `try` are lexical scopes: an alias made inside one ends with it.
  defp scope(ast, acc),
    do: if(scope?(ast), do: %{acc | stack: [hd(acc.stack) | acc.stack]}, else: acc)

  defp scope?({form, _meta, args}) when form in @definitions, do: is_list(args)
  defp scope?({form, _meta, args}) when form in @scopes, do: is_list(args)
  defp scope?({block, _body}) when block in @blocks, do: true
  defp scope?(_ast), do: false

  # A module named from the root, `Elixir.A.B`, is A.B wherever it is defined, and no alias.
  defp visit({:defmodule, _meta, [{:__aliases__, _, [:"Elixir" | names]}, _body]} = ast, acc) do
    [top | _] = acc.stack
    {ast, %{acc | stack: [%{top | module: names} | acc.stack]}}
  end

  # A nested module is also an alias of its last name in the scope around it, as Elixir makes it.
  defp visit({:defmodule, _meta, [{:__aliases__, _, [first | _] = names}, _body]} = ast, acc) do
    [top | rest] = acc.stack

    top =
      if top.module == [] or not is_atom(first),
        do: top,
        else: %{top | aliases: Map.put(top.aliases, first, top.module ++ [first])}

    # At the top of a file the name is read through the aliases there, as Elixir reads it.
    module = if top.module == [], do: expand(names, top), else: top.module ++ names
    {ast, %{acc | stack: [%{top | module: module}, top | rest]}}
  end

  # A definition's scope knows its function's name and arity, for the one function that may pass
  # on a feature it was given.
  defp visit({form, _meta, [head | _]} = ast, acc) when form in @definitions do
    [top | rest] = acc.stack
    {ast, %{acc | stack: [%{top | function: defined(head)} | rest]}}
  end

  # The names an alias reads are not references; an alias of Feature outside Ehos.Licensing is.
  defp visit({:alias, meta, [_ | _] = args}, acc) do
    [top | rest] = acc.stack
    new = aliased(top, args)
    added = Map.values(new.aliases) -- Map.values(top.aliases)
    acc = %{acc | stack: [new | rest]}

    if @feature in added and not inside_licensing?(new),
      do: {{:alias, meta, []}, issue(acc, meta, "Ehos.Licensing.Feature", :struct)},
      else: {{:alias, meta, []}, acc}
  end

  # A boundary that depends on Ehos.Licensing names it in `use Boundary`'s deps: a declaration for
  # the compiler, which reaches no function and no feature.
  defp visit({:use, meta, [{:__aliases__, _, [:Boundary]} | _]}, acc),
    do: {{:use, meta, []}, acc}

  # A local call after `import Ehos.Licensing`, or of a feature after `import ...Features`, is
  # not seen as a check.
  defp visit({:import, meta, [module | _]} = ast, acc) do
    [top | _] = acc.stack

    cond do
      licensing?(module, top) ->
        {{:import, meta, []},
         add(acc, meta, "import", "an import of Ehos.Licensing: #{@by_name}")}

      module?(module, top, @features) and not inside_licensing?(top) ->
        {{:import, meta, []},
         add(acc, meta, "import", "an import of Features outside Ehos.Licensing: #{@name_one}")}

      true ->
        {ast, acc}
    end
  end

  # A call of a function of Ehos.Licensing or Features by name is the one reference to them that
  # is allowed: the module and the name are taken out of the node, so neither is read again as a
  # reference. A field read, `map.enterprise_off`, calls nothing.
  defp visit({{:., dot_meta, [module, fun]}, meta, args}, acc) when is_atom(fun) do
    [top | _] = acc.stack

    cond do
      licensing?(module, top) ->
        {{{:., dot_meta, [nil, nil]}, meta, args}, licensing_call(acc, meta, fun, args)}

      field?(module, meta, args) ->
        {{{:., dot_meta, [module, nil]}, meta, args}, acc}

      module?(module, top, @features) ->
        {{{:., dot_meta, [nil, nil]}, meta, args}, remote(acc, meta, module, fun, args)}

      true ->
        {{{:., dot_meta, [module, nil]}, meta, args}, remote(acc, meta, module, fun, args)}
    end
  end

  defp visit({:enterprise_off, meta, args} = ast, acc) when is_list(args),
    do: {ast, called_off(acc, meta)}

  # The name given to apply/3.
  defp visit({:apply, meta, [_module, :enterprise_off, _args]} = ast, acc),
    do: {ast, called_off(acc, meta)}

  # A check captured on a module that a call answers, as `&licensing().enabled?/1`.
  defp visit({:&, _, [{:/, _, [{{:., _, [{form, _, args}, fun]}, meta, []}, _arity]}]} = ast, acc)
       when fun in @checks and form != :__aliases__ and is_list(args),
       do: {ast, issue(acc, meta, Atom.to_string(fun), "#{fun}/1")}

  defp visit({:/, meta, [{:enterprise_off, _, context}, arity]} = ast, acc)
       when is_atom(context) and is_integer(arity),
       do: {ast, called_off(acc, meta)}

  defp visit({:sigil_H, meta, [{:<<>>, _, parts}, _modifiers]} = ast, acc) do
    first = if meta[:delimiter] == ~s("""), do: meta[:line] + 1, else: meta[:line]
    content = parts |> Enum.filter(&is_binary/1) |> Enum.join()

    {ast, Enum.reduce(EnterpriseOff.refused_lines(content, first), acc, &tag_issue/2)}
  end

  # A struct update of a feature, or a Map function on one, makes another.
  defp visit({:%{}, meta, [{:|, _, [base, _fields]}]} = ast, acc),
    do: {ast, updated(acc, meta, base)}

  defp visit({:|>, meta, [base, {{:., _, [module, fun]}, _, _}]} = ast, acc) do
    [top | _] = acc.stack
    if writes?(module, fun, top), do: {ast, updated(acc, meta, base)}, else: {ast, acc}
  end

  defp visit({:|>, meta, [base, {fun, _, args}]} = ast, acc)
       when fun in [:struct, :struct!] and is_list(args),
       do: {ast, updated(acc, meta, base)}

  defp visit({fun, meta, [{{:., _, _}, _, []} = base | _]} = ast, acc)
       when fun in [:struct, :struct!],
       do: {ast, updated(acc, meta, base)}

  defp visit({:__aliases__, meta, names} = ast, acc), do: {ast, referenced(acc, meta, names)}

  defp visit(atom, acc) when is_atom(atom) and is_map_key(@modules, atom),
    do: {atom, reference(acc, [line: hd(acc.lines)], Map.fetch!(@modules, atom))}

  defp visit(ast, acc), do: {ast, acc}

  defp leave(ast, acc) do
    acc = left(ast, %{acc | lines: tl(acc.lines)})
    {ast, if(scope?(ast), do: %{acc | stack: tl(acc.stack)}, else: acc)}
  end

  defp left({:defmodule, _meta, [{:__aliases__, _, _names}, _body]}, acc),
    do: %{acc | stack: tl(acc.stack)}

  defp left(_ast, acc), do: acc

  # `map.key` and `map.key.other` read a field; `Module.fun` with no parentheses, as a capture
  # writes it, is a call.
  defp field?({_name, _, context}, meta, args) when is_atom(context),
    do: meta[:no_parens] == true and args == []

  defp field?({{:., _, [receiver, _key]}, inner, []}, meta, args),
    do: meta[:no_parens] == true and args == [] and field?(receiver, inner, [])

  defp field?(_module, _meta, _args), do: false

  # Map functions that answer a changed map, and Kernel.struct/2, make a value from another.
  defp writes?({:__aliases__, _, names}, fun, top) do
    case expand(names, top) do
      [:Map] -> fun in @map_writes
      [:Kernel] -> fun in [:struct, :struct!]
      _other -> false
    end
  end

  defp writes?(_module, _fun, _top), do: false

  # `<.enterprise_off>` passes on the feature its tag was given, which the check reads there.
  defp licensing_call(
         %{stack: [%{module: @components, function: {:enterprise_off, 1}} | _]} = acc,
         _meta,
         :off,
         _args
       ),
       do: acc

  defp licensing_call(acc, meta, fun, args) when fun in @checks do
    [top | _] = acc.stack
    if direct?(args, top), do: acc, else: issue(acc, meta, Atom.to_string(fun), "#{fun}/1")
  end

  # `__info__/1` and `module_info/1` hand out the module and its functions without a name.
  defp licensing_call(acc, meta, fun, _args) when fun in @reflection do
    [top | _] = acc.stack

    if inside_licensing?(top),
      do: acc,
      else: add(acc, meta, Atom.to_string(fun), "#{fun} of Ehos.Licensing: #{@by_name}")
  end

  defp licensing_call(acc, _meta, _fun, _args), do: acc

  # A module that a call answers, as Module.concat/1 does, hides that the call is a check.
  defp remote(acc, meta, {form, _, args}, fun, [_feature])
       when fun in @checks and form != :__aliases__ and is_list(args),
       do: issue(acc, meta, Atom.to_string(fun), "#{fun}/1")

  # Features.all/0 hands out every feature with no call that names one.
  defp remote(acc, meta, module, :all, _args) do
    [top | _] = acc.stack

    if module?(module, top, @features) and not inside_licensing?(top),
      do: add(acc, meta, "all", "Features.all/0 outside Ehos.Licensing: #{@name_one}"),
      else: acc
  end

  defp remote(acc, meta, module, fun, _args) when fun in @reflection do
    [top | _] = acc.stack

    if module?(module, top, @features) and not inside_licensing?(top),
      do: add(acc, meta, Atom.to_string(fun), "#{fun} of Features: #{@name_one}"),
      else: acc
  end

  defp remote(acc, meta, _module, :enterprise_off, _args), do: called_off(acc, meta)

  # The name given to Kernel.apply/3, :erlang.apply/3 or Function.capture/3.
  defp remote(acc, meta, _module, fun, [_module_arg, :enterprise_off, _arity])
       when fun in @capturing,
       do: called_off(acc, meta)

  defp remote(acc, meta, module, fun, [base | _]) do
    [top | _] = acc.stack
    if writes?(module, fun, top), do: updated(acc, meta, base), else: acc
  end

  defp remote(acc, _meta, _module, _fun, _args), do: acc

  # `<.enterprise_off>` is read in templates; called as a function, its feature is not.
  defp called_off(acc, meta) do
    [top | _] = acc.stack

    if top.module == @components,
      do: acc,
      else: add(acc, meta, "enterprise_off", "enterprise_off called as a function: #{@as_tag}")
  end

  defp referenced(acc, meta, names) do
    [top | _] = acc.stack
    reference(acc, meta, expand(names, top))
  end

  # `names` is a full module name: a module atom is one already, and no alias renames it.
  defp reference(acc, meta, names) do
    [top | _] = acc.stack

    case {inside_licensing?(top), names} do
      {false, @licensing} ->
        add(
          acc,
          meta,
          "Ehos.Licensing",
          "a reference to Ehos.Licensing outside a call: #{@by_name}"
        )

      {false, @feature} ->
        issue(acc, meta, "Ehos.Licensing.Feature", :struct)

      # Like Features.all/0, the module as a value reaches every feature by a name made at run time.
      {false, @features} ->
        add(acc, meta, "Ehos.Licensing.Features", "Features passed as a value: #{@name_one}")

      _other ->
        acc
    end
  end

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

  # `Elixir.A` names the module A from the root: an alias of A does not rename it.
  defp expand([:"Elixir" | names], _top), do: names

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

  defp defined({:when, _, [head | _]}), do: defined(head)
  defp defined({name, _, args}) when is_atom(name) and is_list(args), do: {name, length(args)}
  defp defined({name, _, context}) when is_atom(name) and is_atom(context), do: {name, 0}
  defp defined(_head), do: nil

  # `Ehos.Licensing` through an alias, or written as an atom.
  defp licensing?({:__aliases__, _, names}, top), do: expand(names, top) == @licensing
  defp licensing?(module, top), do: module?(module, top, @licensing)

  defp module?({:__aliases__, _, names}, top, full), do: expand(names, top) == full
  defp module?(module, _top, full), do: is_atom(module) and module == Module.concat(full)

  defp inside_licensing?(top), do: Enum.take(top.module, 2) == @licensing

  defp updated(acc, meta, base) do
    [top | _] = acc.stack

    if feature_call?(base, top) and not inside_licensing?(top),
      do: issue(acc, meta, "Ehos.Licensing.Feature", :struct),
      else: acc
  end

  defp tag_issue(line, acc) do
    add(acc, [line: line], "<.enterprise_off", """
    feature of <.enterprise_off> that is not a direct call of Ehos.Licensing.Features: write the \
    call itself, with Features under its own name, as Features.idp_sign_in(). A variable, an \
    assign or an alias with another name is not read.\
    """)
  end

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

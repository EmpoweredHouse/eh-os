defmodule Ehos.SharedMocksTest do
  # #1128: a test module that sets the mocks global, or Req.Test shared, holds that mode for its
  # test's process until the process's exit reaches their ownership server, and the next test's
  # stubs can be refused (#1104). `Ehos.DataCase` and `EhosWeb.ConnCase` give both back to private
  # as each test ends; a module that shares them in `setup_all` loses the mode after its first
  # test. This holds every test module (a `defmodule` that uses a case template) to both, each on
  # its own. From `setup_all` it follows the module's own functions, called, captured, piped into
  # or named to `setup_all`, through each local call they make; not a function of another module,
  # in test/support or nested in the file.
  use ExUnit.Case, async: true

  @sharing [
    :set_mox_global,
    :set_mox_from_context,
    :set_req_test_to_shared,
    :set_req_test_from_context
  ]
  @giving_back [[:Ehos, :DataCase], [:EhosWeb, :ConnCase]]

  setup_all do
    %{sharing: sharing_modules()}
  end

  test "a test module that shares the mocks or Req.Test gives them back as each test ends",
       %{sharing: sharing} do
    assert sharing != []

    assert for({name, body} <- sharing, not uses_a_case_that_gives_back?(body), do: name) == []
  end

  test "no test module shares the mocks or Req.Test for all its tests at once",
       %{sharing: sharing} do
    assert for({name, body} <- sharing, shares_in_setup_all?(body), do: name) == []
  end

  # Each test module, by its name, that shares a mode anywhere in its body.
  defp sharing_modules do
    for file <- Path.wildcard("test/**/*_test.exs"),
        not String.starts_with?(file, "test/apps/"),
        file != Path.relative_to_cwd(__ENV__.file),
        {name, body} <- modules(file |> File.read!() |> Code.string_to_quoted!()),
        uses_a_case?(body),
        Enum.any?(refs(body), fn {_kind, ref} -> ref in @sharing end),
        do: {name, body}
  end

  # Each `defmodule` of a file, with its body less the modules nested in it.
  defp modules(ast) do
    {_ast, modules} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _meta, [name, [do: body]]} = node, acc ->
          {node, [{Macro.to_string(name), without_modules(body)} | acc]}

        node, acc ->
          {node, acc}
      end)

    modules
  end

  defp without_modules(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  # Whether a function that shares a mode is reached from a `setup_all` of the module.
  defp shares_in_setup_all?(body) do
    functions = functions(body)

    {_ast, starts} =
      Macro.prewalk(body, [], fn
        {:setup_all, _meta, args} = node, acc -> {node, refs(args) ++ setup_refs(args) ++ acc}
        node, acc -> {node, acc}
      end)

    starts |> reached(functions, MapSet.new()) |> elem(0)
  end

  # Depth first over the module's functions, with one set of the functions already visited, so
  # each is read once: `{true, visited}` as soon as a sharing function is reached.
  defp reached(refs, functions, visited) do
    Enum.reduce_while(refs, {false, visited}, fn
      {_kind, name}, {false, visited} when name in @sharing ->
        {:halt, {true, visited}}

      {:local, name}, {false, visited} when is_map_key(functions, name) ->
        visit(name, functions, visited)

      _other, acc ->
        {:cont, acc}
    end)
  end

  defp visit(name, functions, visited) do
    if name in visited do
      {:cont, {false, visited}}
    else
      case reached(Map.fetch!(functions, name), functions, MapSet.put(visited, name)) do
        {true, visited} -> {:halt, {true, visited}}
        {false, visited} -> {:cont, {false, visited}}
      end
    end
  end

  # The module's functions, by name, each with what all its clauses refer to.
  defp functions(body) do
    {_ast, functions} =
      Macro.prewalk(body, %{}, fn
        {kind, _meta, [head | clause]} = node, acc when kind in [:def, :defp] ->
          {node, Map.update(acc, function_name(head), refs(clause), &(refs(clause) ++ &1))}

        node, acc ->
          {node, acc}
      end)

    functions
  end

  defp function_name({:when, _meta, [{name, _, _args} | _guards]}), do: name
  defp function_name({name, _meta, _args}), do: name

  # What `ast` refers to: `{:local, name}` for a call of the module's own function, by name, with
  # parentheses, captured or piped into; `{:remote, name}` for a call of another module's.
  defp refs(ast) do
    {_ast, refs} =
      Macro.prewalk(ast, [], fn
        {{:., _, [_module, name]}, _meta, args} = node, acc
        when is_atom(name) and is_list(args) ->
          {node, [{:remote, name} | acc]}

        {:&, _, [{:/, _, [{name, _, context}, _arity]}]} = node, acc
        when is_atom(name) and is_atom(context) ->
          {node, [{:local, name} | acc]}

        {:|>, _, [_left, {name, _, context}]} = node, acc
        when is_atom(name) and is_atom(context) ->
          {node, [{:local, name} | acc]}

        {setup, _meta, [arg]} = node, acc when setup in [:setup, :setup_all] ->
          {node, setup_refs([arg]) ++ acc}

        {name, _meta, args} = node, acc when is_atom(name) and name != :. and is_list(args) ->
          {node, [{:local, name} | acc]}

        node, acc ->
          {node, acc}
      end)

    refs
  end

  # What `setup` or `setup_all` is given by name: `:name`, `[:a, :b]`, `{Module, :name}`.
  defp setup_refs([names]) when is_list(names), do: Enum.flat_map(names, &setup_refs([&1]))
  defp setup_refs([name]) when is_atom(name), do: [{:local, name}]
  defp setup_refs([{{:__MODULE__, _, _}, name}]) when is_atom(name), do: [{:local, name}]
  defp setup_refs([{_module, name}]) when is_atom(name), do: [{:remote, name}]
  defp setup_refs(_other), do: []

  defp uses_a_case?(body), do: uses(body) != []

  defp uses_a_case_that_gives_back?(body), do: Enum.any?(uses(body), &(&1 in @giving_back))

  defp uses(body) do
    {_ast, uses} =
      Macro.prewalk(body, [], fn
        {:use, _meta, [{:__aliases__, _, parts} | _opts]} = node, acc ->
          {node, if(case_template?(parts), do: [parts | acc], else: acc)}

        node, acc ->
          {node, acc}
      end)

    uses
  end

  defp case_template?(parts),
    do: parts |> List.last() |> Atom.to_string() |> String.ends_with?("Case")
end

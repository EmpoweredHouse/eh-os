defmodule Ehos.SharedMocksTest do
  # #1128: a test module that sets the mocks global, or Req.Test shared, holds that mode for its
  # test's process until the process's exit reaches their ownership server, and the next test's
  # stubs can be refused (#1104). `Ehos.DataCase` and `EhosWeb.ConnCase` give both back to private
  # as each test ends; a module that shares them in `setup_all` loses the mode after its first
  # test. This holds every test module to both, each `defmodule` of a file on its own. It follows
  # the module's own functions, from `setup_all` or anything that names or calls them, through
  # each local call they make; not a helper of test/support.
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

  # Each test module, by its name, that shares a mode itself or through its own functions.
  defp sharing_modules do
    for file <- Path.wildcard("test/**/*_test.exs"),
        not String.starts_with?(file, "test/apps/"),
        file != Path.relative_to_cwd(__ENV__.file),
        {name, body} <- modules(file |> File.read!() |> Code.string_to_quoted!()),
        reaches?(body, body, MapSet.new()),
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

    Enum.reverse(modules)
  end

  defp without_modules(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  defp shares_in_setup_all?(body) do
    {_ast, setups} =
      Macro.prewalk(body, [], fn
        {:setup_all, _meta, args} = node, acc -> {node, [args | acc]}
        node, acc -> {node, acc}
      end)

    Enum.any?(setups, &reaches?(&1, body, MapSet.new()))
  end

  # Whether `ast` names or calls a function that shares a mode, directly or through a function of
  # `body` that it names or calls, however deep; `seen` keeps a function that calls itself finite.
  defp reaches?(ast, body, seen) do
    names = names(ast)

    Enum.any?(names, &(&1 in @sharing)) or
      Enum.any?(names, fn name ->
        name not in seen and
          Enum.any?(clauses(body, name), &reaches?(&1, body, MapSet.put(seen, name)))
      end)
  end

  # Every atom `ast` holds: a call's name, a function named to `setup`, a captured function.
  defp names(ast) do
    {_ast, names} =
      Macro.prewalk(ast, [], fn
        {name, _meta, args} = node, acc when is_atom(name) and is_list(args) ->
          {node, [name | acc]}

        name, acc when is_atom(name) ->
          {name, [name | acc]}

        node, acc ->
          {node, acc}
      end)

    Enum.uniq(names)
  end

  # The bodies of every clause of the module's function `name`, plain or guarded.
  defp clauses(body, name) do
    {_ast, bodies} =
      Macro.prewalk(body, [], fn
        {kind, _meta, [{:when, _, [{^name, _, _args} | _guards]} | clause]} = node, acc
        when kind in [:def, :defp] ->
          {node, [clause | acc]}

        {kind, _meta, [{^name, _, _args} | clause]} = node, acc when kind in [:def, :defp] ->
          {node, [clause | acc]}

        node, acc ->
          {node, acc}
      end)

    bodies
  end

  defp uses_a_case_that_gives_back?(body) do
    {_ast, used} =
      Macro.prewalk(body, false, fn
        {:use, _meta, [{:__aliases__, _, parts} | _opts]} = node, used ->
          {node, used or parts in @giving_back}

        node, used ->
          {node, used}
      end)

    used
  end
end

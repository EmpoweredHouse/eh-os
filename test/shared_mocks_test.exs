defmodule Ehos.SharedMocksTest do
  # #1128: a test module that sets the mocks global, or Req.Test shared, holds that mode for its
  # test's process until the process's exit reaches their ownership server, and the next test's
  # stubs can be refused (#1104). `Ehos.DataCase` and `EhosWeb.ConnCase` give both back to private
  # as each test ends; a module that shares them in `setup_all` loses the mode after its first
  # test. This holds every test module to both.
  use ExUnit.Case, async: true

  @sharing [
    :set_mox_global,
    :set_mox_from_context,
    :set_req_test_to_shared,
    :set_req_test_from_context
  ]
  @giving_back [[:Ehos, :DataCase], [:EhosWeb, :ConnCase]]

  test "a test module that shares the mocks or Req.Test gives them back as each test ends" do
    assert sharing_modules() != []

    assert for(
             {file, ast} <- sharing_modules(),
             not uses_a_case_that_gives_back?(ast),
             do: file
           ) == []
  end

  test "no test module shares the mocks or Req.Test for all its tests at once" do
    assert for(
             {file, ast} <- sharing_modules(),
             {_name, true} <- shares(ast, false),
             uniq: true,
             do: file
           ) == []
  end

  defp sharing_modules do
    for file <- Path.wildcard("test/**/*_test.exs"),
        not String.starts_with?(file, "test/apps/"),
        file != Path.relative_to_cwd(__ENV__.file),
        ast = file |> File.read!() |> Code.string_to_quoted!(),
        shares(ast, false) != [],
        do: {file, ast}
  end

  # Each call or name of a function that shares a mode, and whether it is inside `setup_all`.
  defp shares({:setup_all, _meta, args}, _in_setup_all), do: shares(args, true)

  defp shares({name, _meta, args}, in_setup_all) when name in @sharing,
    do: [{name, in_setup_all} | shares(args, in_setup_all)]

  defp shares({form, _meta, args}, in_setup_all),
    do: shares(form, in_setup_all) ++ shares(args, in_setup_all)

  defp shares({left, right}, in_setup_all),
    do: shares(left, in_setup_all) ++ shares(right, in_setup_all)

  defp shares(list, in_setup_all) when is_list(list),
    do: Enum.flat_map(list, &shares(&1, in_setup_all))

  defp shares(name, in_setup_all) when name in @sharing, do: [{name, in_setup_all}]
  defp shares(_other, _in_setup_all), do: []

  defp uses_a_case_that_gives_back?(ast) do
    {_ast, used} =
      Macro.prewalk(ast, false, fn
        {:use, _meta, [{:__aliases__, _, parts} | _opts]} = node, used ->
          {node, used or parts in @giving_back}

        node, used ->
          {node, used}
      end)

    used
  end
end

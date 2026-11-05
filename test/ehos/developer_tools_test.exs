defmodule Ehos.DeveloperToolsTest do
  # D-159: the developer tools are tools/ehos_dev, which eh-os takes in :dev and :test only. In
  # those environments their modules are loaded, and boundary does not check a call into another
  # application, so without this test only the image's :prod build would catch a module of the
  # product that names them.
  use ExUnit.Case, async: true

  @tools [[:Ehos, :Dev], [:EhosPlatform], [:EhosDiagrams]]

  test "no module under lib/ names the developer tools, ehos_platform or ehos_diagrams" do
    uses =
      for file <- Path.wildcard("lib/**/*.{ex,exs}"),
          name <- module_names(file),
          tool?(name),
          do: "#{file} names #{Enum.join(name, ".")}"

    assert uses == []
  end

  test "eh-os takes the tools in :dev and :test only, and ehos_platform and ehos_diagrams through them" do
    deps = Map.new(Mix.Project.config()[:deps], &{elem(&1, 0), &1})

    assert {:ehos_dev, [path: "tools/ehos_dev", only: [:dev, :test]]} == deps.ehos_dev
    refute Map.has_key?(deps, :ehos_platform)
    refute Map.has_key?(deps, :ehos_diagrams)
  end

  # Every module name the source writes, read from its syntax rather than its compiled code: a
  # call, an alias, a struct, a `@behaviour` or a module attribute computed at compile time alike,
  # and `alias Ehos.{Dev}` as `Ehos.Dev`. Text in a string or a doc is not a name.
  defp module_names(file) do
    {_ast, names} =
      file
      |> File.read!()
      |> Code.string_to_quoted!(file: file)
      |> Macro.prewalk([], fn
        {{:., _, [{:__aliases__, _, base}, :{}]}, _, children} = node, names ->
          {node, for({:__aliases__, _, rest} <- children, do: base ++ rest) ++ names}

        {:__aliases__, _, parts} = node, names ->
          {node, [parts | names]}

        node, names ->
          {node, names}
      end)

    names
  end

  defp tool?(name), do: Enum.any?(@tools, &List.starts_with?(name, &1))
end

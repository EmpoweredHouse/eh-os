defmodule Ehos.DeveloperToolsTest do
  # D-159: the developer tools are tools/ehos_dev, which eh-os takes in :dev and :test only. In
  # those environments their modules are loaded, and boundary does not check a call into another
  # application, so without this test only the image's :prod build would catch a module of the
  # product that uses them.
  use ExUnit.Case, async: true

  @tools [[:Ehos, :Dev], [:EhosPlatform], [:EhosDiagrams]]
  @applications [:ehos_dev, :ehos_platform, :ehos_diagrams]
  @lib Path.expand("../../lib", __DIR__)

  # The compiled modules see every call made at run time, from a template too; the sources see
  # what leaves no call behind: a module attribute computed at compile time, a struct, a
  # `@behaviour`. Each misses what the other finds.
  test "no module under lib/ calls the developer tools, ehos_platform or ehos_diagrams" do
    modules = product_modules()
    assert modules != []

    calls =
      for module <- modules,
          {callee, function, arity} <- remote_calls(module),
          callee |> Module.split() |> Enum.map(&String.to_atom/1) |> tool?(),
          do: "#{inspect(module)} calls #{inspect(callee)}.#{function}/#{arity}"

    assert calls == []
  end

  test "no source under lib/ names the developer tools, ehos_platform or ehos_diagrams, or their applications" do
    files = Path.wildcard(Path.join(@lib, "**/*.{ex,exs}"))
    assert files != []

    uses =
      for file <- files,
          name <- module_names(file),
          tool?(name),
          do: "#{Path.relative_to(file, @lib)} names #{Enum.join(name, ".")}"

    assert uses == []
  end

  test "eh-os takes the tools in :dev and :test only, and ehos_platform and ehos_diagrams through them" do
    deps = Map.new(Mix.Project.config()[:deps], &{elem(&1, 0), &1})

    assert {:ehos_dev, [path: "tools/ehos_dev", only: [:dev, :test]]} == deps.ehos_dev
    refute Map.has_key?(deps, :ehos_platform)
    refute Map.has_key?(deps, :ehos_diagrams)
  end

  # The application's modules compiled from lib/; the test build also compiles test/support/ and
  # conformance/lib/, whose modules may call the tools.
  defp product_modules do
    {:ok, modules} = :application.get_key(:ehos, :modules)

    Enum.filter(modules, fn module ->
      module.module_info(:compile)[:source]
      |> to_string()
      |> String.starts_with?(@lib <> "/")
    end)
  end

  # Every function of another module the compiled module calls, as its BEAM file records it. The
  # file in ebin/, since `mix test --cover` loads the modules cover-compiled, from no file.
  defp remote_calls(module) do
    beam = :ehos |> :code.lib_dir() |> Path.join("ebin/#{module}.beam") |> String.to_charlist()
    {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(beam, [:imports])
    Enum.filter(imports, fn {callee, _function, _arity} -> elixir_module?(callee) end)
  end

  defp elixir_module?(module), do: String.starts_with?(Atom.to_string(module), "Elixir.")

  # Every module name the source writes, read from its syntax: an alias, a struct, a `@behaviour`
  # or a call alike, `alias Ehos.{Dev}` as `Ehos.Dev`, a module written as an atom
  # (`:"Elixir.Ehos.Dev"`), and the tools' applications by name, as in
  # `Application.ensure_all_started(:ehos_platform)`. Text in a string or a doc is not a name.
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

        atom, names when atom in @applications ->
          {atom, [[atom] | names]}

        atom, names when is_atom(atom) ->
          {atom, atom_name(atom) ++ names}

        node, names ->
          {node, names}
      end)

    names
  end

  defp atom_name(atom) do
    case Atom.to_string(atom) do
      "Elixir." <> module -> [module |> String.split(".") |> Enum.map(&String.to_atom/1)]
      _other -> []
    end
  end

  defp tool?([application]) when application in @applications, do: true
  defp tool?(name), do: Enum.any?(@tools, &List.starts_with?(name, &1))
end

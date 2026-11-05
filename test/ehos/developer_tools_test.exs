defmodule Ehos.DeveloperToolsTest do
  # D-159: the developer tools are tools/ehos_dev, which eh-os takes in :dev and :test only. In
  # those environments their modules are loaded, and boundary does not check a call into another
  # application, so without this test only the image's :prod build would catch a module of the
  # product that calls them.
  use ExUnit.Case, async: true

  @tools [Ehos.Dev, EhosPlatform, EhosDiagrams]
  @lib Path.expand("lib", File.cwd!())

  test "no module under lib/ calls the developer tools, ehos_platform or ehos_diagrams" do
    calls =
      for module <- product_modules(),
          {callee, function, arity} <- remote_calls(module),
          tool?(callee),
          do: "#{inspect(module)} calls #{inspect(callee)}.#{function}/#{arity}"

    assert calls == []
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
    imports
  end

  defp tool?(module) do
    name = inspect(module)
    Enum.any?(@tools, &(name == inspect(&1) or String.starts_with?(name, inspect(&1) <> ".")))
  end
end

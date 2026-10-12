defmodule Ehos.Dev.TofuModulesTest do
  # D-84, D-92: the sizes `EhosPlatform.Server.Provider` knows are the ones this checkout's OpenTofu
  # modules declare and set. The provider's code lives in ehos_platform and the modules here, so
  # this is where the two are held together, on every pull request that changes either.
  use ExUnit.Case, async: true

  alias EhosPlatform.Server.Provider
  alias EhosPlatform.Source

  @source Ehos.Dev.source()

  test "every size variable is one its provider's module declares" do
    for name <- Provider.names(), {:ok, provider} = Provider.parse(name) do
      variables = File.read!(Path.join(Source.module(@source, name), "variables.tf"))

      for {_option, variable} <- Provider.size_options(provider),
          do: assert(variables =~ ~s(variable "#{variable}" {))
    end
  end

  test "every size attribute is one its provider's module sets from a variable" do
    for name <- Provider.names(), {:ok, provider} = Provider.parse(name) do
      main = File.read!(Path.join(Source.module(@source, name), "main.tf"))

      for path <- Provider.size_attributes(provider),
          attribute = List.last(path),
          do: assert(main =~ ~r/^\s*#{attribute}\s*=\s*var\./m, "#{name}: #{attribute}")
    end
  end
end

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

  # ehos-tools#430: a provider whose server `down` lifts the protection from asks the provider for
  # it from the variable `down` sets false; one without it declares no such variable, which
  # `down` would set to no effect.
  test "the providers with deletion protection set it from the variable down lifts" do
    for name <- Provider.names(), {:ok, provider} = Provider.parse(name) do
      module = Source.module(@source, name)
      variables = File.read!(Path.join(module, "variables.tf"))
      main = File.read!(Path.join(module, "main.tf"))

      if Provider.deletion_protection?(provider) do
        attribute = Provider.protection_attribute(provider)
        assert variables =~ ~s(variable "deletion_protection" {), name

        # On by default: a server is made protected unless something says otherwise.
        assert variables =~
                 ~r/variable "deletion_protection" \{[^}]*default\s*=\s*true/s,
               name

        assert main =~ ~r/^\s*#{attribute}\s*=\s*var\.deletion_protection$/m, name

        # Where `down` lifts no protection, OpenTofu's provider must, or a destroy stops at a
        # server it has taken the address and the rules from (hashicorp/aws's `force_destroy`).
        unless Provider.lifted_before_removal?(provider),
          do: assert(main =~ ~r/^\s*force_destroy\s*=\s*true$/m, name)
      else
        refute variables =~ "deletion_protection", name
      end
    end
  end
end

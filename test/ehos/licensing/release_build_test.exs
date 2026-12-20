defmodule Ehos.Licensing.ReleaseBuildTest do
  # D-247 (#2700): a production build trusts only the release's own keys and features.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.ReleaseBuild

  @moduletag evidence: "D-247"

  test "a production build with the release's own implementation builds" do
    assert ReleaseBuild.check!(:prod, Ehos.Licensing.ReleaseImpl) == :ok
  end

  test "a production build with another implementation does not build, and names the setting" do
    assert_raise CompileError,
                 "config :ehos, Ehos.Licensing.Release, impl: Ehos.Licensing.ReleaseMock in a " <>
                   "production build: a release trusts only Ehos.Licensing.ReleaseImpl",
                 fn -> ReleaseBuild.check!(:prod, Ehos.Licensing.ReleaseMock) end
  end

  test "a build for the tests or for development may use the tests' mock" do
    assert ReleaseBuild.check!(:test, Ehos.Licensing.ReleaseMock) == :ok
    assert ReleaseBuild.check!(:dev, Ehos.Licensing.ReleaseMock) == :ok
  end

  # The check is made in Ehos.Licensing.Release's body, where a production build compiles it; a
  # test runs in no production build, so it holds the call itself, read as the compiler reads it:
  # a comment, or the call moved into a function, does not count.
  test "Ehos.Licensing.Release makes the check with the build's environment when it compiles" do
    assert "lib/ehos/licensing/release.ex" |> File.read!() |> checked_in_body?()
  end

  test "the call counts only as an expression of the module's body" do
    body = ":ok = ReleaseBuild.check!(Mix.env(), @impl_module)"

    assert checked_in_body?("defmodule Ehos.Licensing.Release do\n  #{body}\nend\n")
    refute checked_in_body?("defmodule Ehos.Licensing.Release do\n  # #{body}\nend\n")
    refute checked_in_body?("defmodule Ehos.Licensing.Release do\n  def c, do: #{body}\nend\n")
    refute checked_in_body?("defmodule Ehos.Licensing.Release do\n  if false, do: #{body}\nend\n")
  end

  defp checked_in_body?(source) do
    [body] =
      for {:defmodule, _, [{:__aliases__, _, [:Ehos, :Licensing, :Release]}, [do: body]]} <-
            source |> Code.string_to_quoted!() |> expressions(),
          do: body

    Enum.any?(expressions(body), fn
      {:=, _,
       [
         :ok,
         {{:., _, [{:__aliases__, _, [:ReleaseBuild]}, :check!]}, _,
          [{{:., _, [{:__aliases__, _, [:Mix]}, :env]}, _, []}, {:@, _, [{:impl_module, _, _}]}]}
       ]} ->
        true

      _other ->
        false
    end)
  end

  defp expressions({:__block__, _, expressions}), do: expressions
  defp expressions(expression), do: [expression]
end

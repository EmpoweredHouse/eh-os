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
  # test runs in no production build, so it holds the call itself.
  test "Ehos.Licensing.Release makes the check with the build's environment when it compiles" do
    assert File.read!("lib/ehos/licensing/release.ex") =~
             ":ok = ReleaseBuild.check!(Mix.env(), @impl_module)"
  end
end

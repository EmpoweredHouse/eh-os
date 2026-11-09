defmodule Ehos.Dev.EnvironmentTest do
  # Reads the real environment and changes nothing in it, held to the behaviour's types.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Dev.EnvironmentImpl, behaviour: Ehos.Dev.Environment

  test "reads a variable that is set" do
    assert get("PATH") == System.get_env("PATH")
  end

  test "answers nil for a variable that is not set" do
    assert get("EHOS_DEV_ENVIRONMENT_TEST_NEVER_SET") == nil
  end
end

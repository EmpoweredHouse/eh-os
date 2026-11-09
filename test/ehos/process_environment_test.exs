defmodule Ehos.ProcessEnvironmentTest do
  # #1398: config/runtime.exs reads its settings from System.get_env/0's map, and what that
  # raises at start goes to a terminal or a log, formatted with its stacktrace.
  use ExUnit.Case, async: true

  alias Ehos.DeploymentIdentities.GitHubKeys
  alias Ehos.ProcessEnvironment

  doctest ProcessEnvironment

  @env %{"EHOS_EGRESS_PROXY" => "no-port", "A_TOKEN" => "the-token-value"}

  test "a refusal of GitHubKeys.from_env!/1 names the variable, and prints no value" do
    assert {%ArgumentError{message: "EHOS_EGRESS_PROXY must be host:port"}, printed} =
             raised(fn -> GitHubKeys.from_env!(@env) end)

    refute printed =~ "the-token-value"
    refute printed =~ "no-port"
  end

  test "a function the build lacks is named, without the environment it was given" do
    # As a stale build lacks a from_env!/1 that config/runtime.exs calls; captured, so the compiler
    # does not refuse the call.
    gone = Function.capture(GitHubKeys, :from_env_gone!, 1)

    assert {%RuntimeError{message: message}, printed} =
             raised(fn -> gone.(@env) end)

    assert message =~
             "UndefinedFunctionError in Ehos.DeploymentIdentities.GitHubKeys.from_env_gone!/1"

    refute printed =~ "the-token-value"
  end

  test "an error that holds its term is named by its kind, without the term" do
    assert {%RuntimeError{message: message}, printed} =
             raised(fn -> Map.fetch!(@env, "EHOS_MISSING") end)

    assert message =~ "KeyError in "
    refute printed =~ "the-token-value"
  end

  # What read!/1 raised, and how Elixir prints it at start, with its stacktrace.
  defp raised(read) do
    ProcessEnvironment.read!(read)
    flunk("read!/1 raised nothing")
  rescue
    exception -> {exception, Exception.format(:error, exception, __STACKTRACE__)}
  end
end

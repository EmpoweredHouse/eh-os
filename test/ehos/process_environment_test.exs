defmodule Ehos.ProcessEnvironmentTest do
  # #1398: config/runtime.exs reads its settings from System.get_env/0's map, and what that
  # raises at start goes to a terminal or a log, formatted with its stacktrace.
  use ExUnit.Case, async: true

  alias Ehos.DeploymentIdentities.GitHubKeys
  alias Ehos.ProcessEnvironment

  doctest ProcessEnvironment

  @env %{"EHOS_EGRESS_PROXY" => "no-port", "A_TOKEN" => "the-token-value"}

  @not_shown " while EHOS read its settings from the environment. EHOS does not show the " <>
               "message, because it can contain the values of the environment. Call the " <>
               "function in a test to see the message."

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

    assert {%RuntimeError{message: message}, printed} = raised(fn -> gone.(@env) end)

    assert message ==
             "UndefinedFunctionError in " <>
               "Ehos.DeploymentIdentities.GitHubKeys.from_env_gone!/1" <> @not_shown

    refute printed =~ "the-token-value"
  end

  test "an error that holds its term is named by its kind and EHOS's function, without the term" do
    assert {%RuntimeError{message: message}, printed} = raised(fn -> fetched(@env) end)

    assert message == "KeyError in Ehos.ProcessEnvironmentTest.fetched/1" <> @not_shown
    refute printed =~ "the-token-value"
  end

  test "an ArgumentError that Elixir or a library raised is named, without the text it quotes" do
    # Date's message quotes the text, and :erlang.binary_to_integer/1's frame holds it.
    for {read, named} <- [{&dated/1, "dated/1"}, {&integer/1, "integer/1"}] do
      assert {%RuntimeError{message: message}, printed} = raised(fn -> read.(@env) end)

      assert message == "ArgumentError in Ehos.ProcessEnvironmentTest.#{named}" <> @not_shown
      refute printed =~ "the-token-value"
    end
  end

  test "an ArgumentError that a failed <> raises in EHOS's own function is named, without the value" do
    assert {%RuntimeError{message: message}, printed} =
             raised(fn -> joined(%{"EHOS_NAME" => ~c"the-token-value"}) end)

    assert message == "ArgumentError in Ehos.ProcessEnvironmentTest.joined/1" <> @not_shown
    refute printed =~ "the-token-value"
  end

  test "a throw or an exit is named, without what it carried" do
    for {read, said} <- [
          {&thrown/1, "throw in Ehos.ProcessEnvironmentTest.thrown/1"},
          {&exited/1, "exit in Ehos.ProcessEnvironmentTest.exited/1"}
        ] do
      assert {%RuntimeError{message: message}, printed} = raised(fn -> read.(@env) end)

      assert message == said <> @not_shown
      refute printed =~ "the-token-value"
    end
  end

  test "a frame of a fun, which :erlang.raise/3 accepts, is stripped as well" do
    frames = [{fn -> :ok end, [@env], []}, {Ehos.ProcessEnvironmentTest, :fetched, [@env], []}]

    assert {%RuntimeError{message: message}, printed} =
             raised(fn -> :erlang.raise(:error, %KeyError{key: "X", term: @env}, frames) end)

    assert message == "KeyError in Ehos.ProcessEnvironmentTest.fetched/1" <> @not_shown
    refute printed =~ "the-token-value"
  end

  # A function of the test's, as a from_env!/1 is EHOS's, that fails in a built-in.
  def fetched(env), do: Map.fetch!(env, "EHOS_MISSING")

  # A keyword list, as a from_env!/1 answers: a call in tail position would leave no frame.
  def dated(env), do: [date: Date.from_iso8601!(env["A_TOKEN"])]
  def integer(env), do: [port: String.to_integer(env["A_TOKEN"])]
  def thrown(env), do: throw(env)
  def exited(env), do: exit({:bad, env})

  # As a from_env!/1 that joins a value it did not check to be a binary: here a charlist.
  def joined(env), do: "EHOS_" <> env["EHOS_NAME"]

  # What read!/1 raised, and how Elixir prints it at start, with its stacktrace.
  defp raised(read) do
    ProcessEnvironment.read!(read)
    flunk("read!/1 raised nothing")
  rescue
    exception in [ArgumentError, RuntimeError] ->
      {exception, Exception.format(:error, exception, __STACKTRACE__)}
  end
end

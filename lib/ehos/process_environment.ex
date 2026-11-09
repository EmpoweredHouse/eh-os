defmodule Ehos.ProcessEnvironment do
  @moduledoc """
  Runs `config/runtime.exs`'s reading of the process environment so that what it raises carries no
  value of it (#1398).

  `config/runtime.exs` holds `System.get_env/0`'s map and gives it to each module's `from_env!/1`.
  Some errors print what they were given: a call that fails before its function runs (a function
  that a stale build lacks, a clause that does not match) prints its arguments, and a `KeyError` or
  a `MatchError` prints its term. Any of them would print every variable, a token among them.

  `read!/1` runs the reading and raises again what it raised, with no argument in the stacktrace.
  An `ArgumentError` keeps its message: the refusals of the `from_env!/1` functions are of that
  kind, and they name the variable, never its value (`CONTRIBUTING.md`, "Code"). Any other
  exception becomes a `RuntimeError` that names its kind and the function that raised it.
  """

  use Boundary

  @doc """
  Runs `read`, and raises again what it raises without the values it could carry.

      iex> Ehos.ProcessEnvironment.read!(fn -> :read end)
      :read
  """
  @spec read!((-> result)) :: result when result: term()
  def read!(read) do
    read.()
  rescue
    exception ->
      reraise without_values(exception, __STACKTRACE__), without_arguments(__STACKTRACE__)
  end

  defp without_values(%ArgumentError{} = exception, _stacktrace), do: exception

  defp without_values(exception, stacktrace) do
    RuntimeError.exception(
      "#{inspect(exception.__struct__)} in #{raised_in(stacktrace)} while EHOS read its settings " <>
        "from the environment. EHOS does not show the message, because it can contain the " <>
        "values of the environment. Call the function in a test to see the message."
    )
  end

  defp raised_in([{module, function, arguments, _location} | _frames]),
    do: Exception.format_mfa(module, function, arity(arguments))

  defp raised_in([{function, arguments, _location} | _frames]),
    do: Exception.format_fa(function, arity(arguments))

  defp raised_in([]), do: "an unknown function"

  defp without_arguments(stacktrace), do: Enum.map(stacktrace, &without_arguments_in/1)

  defp without_arguments_in({module, function, arguments, location}),
    do: {module, function, arity(arguments), location}

  defp without_arguments_in({function, arguments, location}),
    do: {function, arity(arguments), location}

  defp arity(arguments) when is_list(arguments), do: length(arguments)
  defp arity(arity), do: arity
end

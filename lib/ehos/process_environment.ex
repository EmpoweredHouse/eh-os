defmodule Ehos.ProcessEnvironment do
  @moduledoc """
  Runs `config/runtime.exs`'s reading of the process environment so that what it raises carries no
  value of it (#1398).

  `config/runtime.exs` holds `System.get_env/0`'s map and gives it to each module's `from_env!/1`.
  Some errors print what they were given: a call that fails before its function runs (a function
  that a stale build lacks, a clause that does not match) prints its arguments, a `KeyError` or a
  `MatchError` prints its term, and an `ArgumentError` of Elixir's or a library's can quote the
  text it refused. Any of them would print a variable, or every variable, a token among them.

  `read!/1` runs the reading and raises again what it raised, with no argument in the stacktrace.
  An `ArgumentError` that EHOS's own code raised with `raise/2` keeps its message: the refusals of
  the `from_env!/1` functions are of that kind, and they name their variable and quote no other
  (`CONTRIBUTING.md`, "Code"). Anything else, another exception, a throw or an exit, becomes a
  `RuntimeError` that names its kind and the function of EHOS's that it came from.
  """

  use Boundary

  @doc """
  Runs `read`, and raises again what it raises, throws or exits with, without the values it could
  carry.

      iex> Ehos.ProcessEnvironment.read!(fn -> :read end)
      :read
  """
  @spec read!((-> result)) :: result when result: term()
  def read!(read) do
    read.()
  rescue
    exception ->
      reraise without_values(exception, __STACKTRACE__), without_arguments(__STACKTRACE__)
  catch
    kind, _reason ->
      reraise refused(Atom.to_string(kind), __STACKTRACE__), without_arguments(__STACKTRACE__)
  end

  # Raised by EHOS's own code, with a message it wrote. An ArgumentError a failed `<>` or a
  # re-raise puts in an EHOS function carries error_info, and a message that quotes the value.
  defp without_values(%ArgumentError{} = exception, [{module, _, _, location} | _] = stacktrace) do
    if ehos?(module) and not Keyword.has_key?(location, :error_info),
      do: exception,
      else: refused(inspect(ArgumentError), stacktrace)
  end

  defp without_values(exception, stacktrace),
    do: refused(inspect(exception.__struct__), stacktrace)

  defp refused(kind, stacktrace) do
    RuntimeError.exception(
      "#{kind} in #{raised_in(stacktrace)} while EHOS read its settings from the environment. " <>
        "EHOS does not show the message, because it can contain the values of the environment. " <>
        "Call the function in a test to see the message."
    )
  end

  # The function of EHOS's that failed, rather than the built-in it called, which says nothing of
  # which setting it was.
  defp raised_in(stacktrace),
    do: stacktrace |> Enum.find(List.first(stacktrace), &ehos?(elem(&1, 0))) |> named()

  defp named({module, function, arguments, _location}),
    do: Exception.format_mfa(module, function, arity(arguments))

  # No frame, or a {fun, arguments, location} one, which :erlang.raise/3 accepts.
  defp named(_frame), do: "an unknown function"

  # Not this module: read!/1's own frame names no setting. Not a fun, a frame's first element
  # where :erlang.raise/3 was given {fun, arguments, location}.
  defp ehos?(__MODULE__), do: false

  defp ehos?(module),
    do: is_atom(module) and String.starts_with?(Atom.to_string(module), "Elixir.Ehos.")

  defp without_arguments(stacktrace), do: Enum.map(stacktrace, &without_arguments_in/1)

  # A frame is {module, function, arguments, location} or {fun, arguments, location}: the
  # arguments are always the last but one. The location keeps the file and the line only, since
  # error_info's cause can hold the value.
  defp without_arguments_in(frame) do
    last = tuple_size(frame) - 1

    frame
    |> put_elem(last - 1, arity(elem(frame, last - 1)))
    |> put_elem(last, Keyword.take(elem(frame, last), [:file, :line]))
  end

  defp arity(arguments) when is_list(arguments), do: length(arguments)
  defp arity(arity), do: arity
end

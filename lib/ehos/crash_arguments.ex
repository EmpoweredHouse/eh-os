defmodule Ehos.CrashArguments do
  @moduledoc """
  Keeps the arguments of the function where a process stopped out of EHOS's logs.

  When a process stops on an error, its report holds the stack of calls, and the top call of a
  function that no clause matched holds the arguments it was given. In a console page, those are
  the fields of a form: a code from a people manager, a code from an app, an email address. The
  last event of a page is written with `:filter_parameters`, which hides its `value`, but the
  arguments in the stack are not. This primary filter of `:logger` puts the arity in the place of
  the arguments of each call in a stack, and keeps only the file and the line of its location, in
  every report of OTP that has a stack: a stopped process, a crash. The log keeps the module, the function and
  the line. It runs before Elixir's translator, which `:logger` adds first.

  It does not hide the start arguments of a supervisor's child, a value that an exception's own
  message prints, such as the term of a
  `MatchError` or the map of a `KeyError`, nor the last message of a process that is not a page,
  nor a log line that is not a report, such as a request's crash that the web server writes.
  """

  @id :ehos_crash_arguments

  @line "A process stopped. EHOS did not write its report: the report could not be read " <>
          "without the values it holds."

  @doc "Adds the filter to `:logger`'s primary configuration, once."
  @spec add() :: :ok
  def add do
    case :logger.add_primary_filter(@id, {&filter/2, []}) do
      :ok -> :ok
      {:error, {:already_exist, @id}} -> :ok
    end
  end

  @doc """
  The log event as it goes on: a report, which OTP labels, with the arity in the place of each
  call's arguments, or `:ignore` for any other event, which leaves it to the other filters.
  """
  @spec filter(:logger.log_event(), term()) :: :logger.filter_return()
  def filter(%{msg: {:report, %{label: _label} = report}} = event, _arg) do
    %{event | msg: {:report, without_arguments(report)}}
  rescue
    # `:logger` removes a filter that raises, and would write every later report as it is: one
    # report it cannot read is written as one line instead.
    _error -> %{event | msg: {:string, @line}}
  end

  def filter(_event, _arg), do: :ignore

  # A call in a stack of calls: `{module, function, arguments or arity, location}`, or
  # `{fun, arguments or arity, location}`, which `:erlang.raise/3` accepts.
  defp without_arguments({module, function, arguments, location})
       when is_atom(module) and is_atom(function) and is_list(location) and
              (is_integer(arguments) or (is_list(arguments) and arguments != [])),
       do: frame([module, function], arguments, location)

  defp without_arguments({fun, arguments, location})
       when is_function(fun) and is_list(location) and
              (is_integer(arguments) or (is_list(arguments) and arguments != [])),
       do: frame([fun], arguments, location)

  defp without_arguments([head | tail]), do: [without_arguments(head) | without_arguments(tail)]

  defp without_arguments(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> without_arguments() |> List.to_tuple()

  defp without_arguments(map) when is_map(map),
    do: :maps.map(fn _key, value -> without_arguments(value) end, map)

  defp without_arguments(term), do: term

  # A frame's location keeps the file and the line: `error_info` can hold the value too. A list of
  # arguments that is not a proper list is no frame, and is walked as any other term. A term of
  # the same shape that is no frame, in a state or a message, loses its list too.
  defp frame(call, arguments, location) do
    case arity(arguments) do
      nil -> (call ++ [arguments, location]) |> List.to_tuple() |> walked()
      arity -> List.to_tuple(call ++ [arity, kept(location)])
    end
  end

  defp kept(location), do: for({key, _value} = pair <- location, key in [:file, :line], do: pair)

  defp walked(tuple),
    do: tuple |> Tuple.to_list() |> Enum.map(&without_arguments/1) |> List.to_tuple()

  defp arity(arity) when is_integer(arity), do: arity
  defp arity(arguments), do: arity(arguments, 0)

  defp arity([], count), do: count
  defp arity([_head | tail], count), do: arity(tail, count + 1)
  defp arity(_improper, _count), do: nil
end

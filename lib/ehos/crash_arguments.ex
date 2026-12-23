defmodule Ehos.CrashArguments do
  @moduledoc """
  Keeps the arguments of a crashed function out of EHOS's logs.

  When a process stops on an error, its report holds the stack of calls, and the top call of a
  function that no clause matched holds the arguments it was given. In a console page, those are
  the fields of a form: a code from a people manager, a code from an app, an email address.
  `:filter_parameters` applies to a request's parameters only, and LiveView hides the values of
  the last event, not the arguments in the stack. This primary filter of `:logger` puts the arity
  in the place of each call's arguments in every report of a stopped process, so the log keeps the
  module, the function and the line, and nothing that was passed to it. It runs before Elixir's
  translator, which `:logger` adds first, so it changes the report before it is written.
  """

  @id :ehos_crash_arguments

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
  def filter(%{msg: {:report, %{label: _label} = report}} = event, _arg),
    do: %{event | msg: {:report, without_arguments(report)}}

  def filter(_event, _arg), do: :ignore

  # A call in a stack of calls: `{module, function, arguments or arity, location}`.
  defp without_arguments({module, function, arguments, location})
       when is_atom(module) and is_atom(function) and is_list(arguments) and is_list(location),
       do: {module, function, length(arguments), location}

  defp without_arguments([head | tail]), do: [without_arguments(head) | without_arguments(tail)]

  defp without_arguments(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> without_arguments() |> List.to_tuple()

  defp without_arguments(map) when is_map(map),
    do: :maps.map(fn _key, value -> without_arguments(value) end, map)

  defp without_arguments(term), do: term
end

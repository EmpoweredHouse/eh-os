defmodule Ehos.Environments.Ephemeral do
  @moduledoc """
  The installation's settings for ephemeral environments (D-98): how long one lives unless asked
  otherwise, the longest it may be given at once, and how many there may be for one application and
  in all.

  The chart gives them as `EHOS_EPHEMERAL`, a JSON object of positive whole numbers:
  `defaultHours` (24), `maxHours` (168, seven days), `perApplication` (3) and `perInstallation` (6),
  any of which may be missing. Read when the governance plane starts, which refuses to start on
  anything else, as it does on a list of data resources it cannot read.
  """

  @defaults %{default_hours: 24, max_hours: 168, per_application: 3, per_installation: 6}

  @fields %{
    "defaultHours" => :default_hours,
    "maxHours" => :max_hours,
    "perApplication" => :per_application,
    "perInstallation" => :per_installation
  }

  # Nobody needs an environment for longer than a year at once, and a bound keeps a date in range.
  @longest_hours 24 * 366

  @typedoc "The settings, each a positive whole number."
  @type t :: %{
          default_hours: pos_integer(),
          max_hours: pos_integer(),
          per_application: pos_integer(),
          per_installation: pos_integer()
        }

  @doc "The installation's settings: what the chart gave, over the defaults."
  @spec settings() :: t()
  def settings do
    given = :ehos |> Application.get_env(__MODULE__, []) |> Keyword.get(:settings, %{})
    Map.merge(@defaults, given)
  end

  @doc """
  Reads `EHOS_EPHEMERAL`. Refused, with a sentence for the log, unless it is a JSON object whose
  known fields are whole numbers from 1, the hours at most #{@longest_hours}, and the default at
  most the maximum.
  """
  @spec settings(String.t()) :: {:ok, map()} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    with {:ok, object} when is_map(object) <- Jason.decode(json),
         {:ok, given} <- fields(object),
         :ok <- in_order(Map.merge(@defaults, given)) do
      {:ok, given}
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _not_an_object -> {:error, "the ephemeral environments' settings are not a JSON object"}
    end
  end

  defp fields(object) do
    Enum.reduce_while(@fields, {:ok, %{}}, fn {field, key}, {:ok, acc} ->
      case Map.fetch(object, field) do
        :error ->
          {:cont, {:ok, acc}}

        {:ok, value} when is_integer(value) and value >= 1 ->
          {:cont, {:ok, Map.put(acc, key, value)}}

        {:ok, _other} ->
          {:halt, {:error, "#{field} must be a whole number from 1"}}
      end
    end)
  end

  defp in_order(%{default_hours: default, max_hours: max}) do
    cond do
      max > @longest_hours -> {:error, "maxHours must be at most #{@longest_hours}"}
      default > max -> {:error, "defaultHours must be at most maxHours"}
      true -> :ok
    end
  end

  @doc """
  The seconds a console's field of hours asks for: nil, the installation's default, for an empty
  field; the hours as seconds for a whole number from 1; `:invalid` for anything else, which
  `expires_at/2` refuses as `:invalid_expiry`.
  """
  @spec seconds_from_hours(term()) :: pos_integer() | nil | :invalid
  def seconds_from_hours(hours) when hours in [nil, ""], do: nil

  def seconds_from_hours(hours) when is_binary(hours) do
    case Integer.parse(String.trim(hours)) do
      {whole, ""} when whole >= 1 -> whole * 3600
      _not_whole -> :invalid
    end
  end

  def seconds_from_hours(_other), do: :invalid

  @doc """
  When an ephemeral environment asked to live `seconds` from `now` expires: the installation's
  default when `seconds` is nil, and refused as `:expiry_too_long` past the maximum or
  `:invalid_expiry` for anything but a whole number of seconds from 60.
  """
  @spec expires_at(DateTime.t(), term()) ::
          {:ok, DateTime.t()} | {:error, :expiry_too_long | :invalid_expiry}
  def expires_at(now, seconds \\ nil)

  def expires_at(now, nil), do: {:ok, DateTime.add(now, settings().default_hours * 3600)}

  def expires_at(now, seconds) when is_integer(seconds) and seconds >= 60 do
    if seconds <= settings().max_hours * 3600,
      do: {:ok, DateTime.add(now, seconds)},
      else: {:error, :expiry_too_long}
  end

  def expires_at(_now, _seconds), do: {:error, :invalid_expiry}
end

defmodule Ehos.Environments.Ephemeral do
  @moduledoc """
  The installation's settings for ephemeral environments (D-98): how long one lives unless asked
  otherwise, the longest it may be given at once, and how many there may be for one application and
  in all.

  The chart gives them as `EHOS_EPHEMERAL`, a JSON object of positive whole numbers:
  `defaultHours` (24), `maxHours` (168, seven days), `perApplication` (3) and `perInstallation` (6),
  any of which may be missing; and an ephemeral environment's `quota` and `limits`, unless its
  template names its own, with the `ceiling` a template's quota is held to (`Ehos.Cluster.Quota`).
  Read when the governance plane starts, which refuses to start on anything else, as it does on a
  list of data resources it cannot read.
  """

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.Settings

  # The chart's defaults (deploy/charts/ehos/values.yaml, `environments.ephemeral`): the settings
  # where the chart gives none, and under what an older chart's settings leave out. The chart's
  # empty ceiling stands for `environments.quota`, production's quota, which `from_env!/2` and
  # `settings/2` are given (#1266): it is written once, in `Ehos.Environments.Quotas`.
  @defaults %{
    default_hours: 24,
    max_hours: 168,
    per_application: 3,
    per_installation: 6,
    quota: %{
      "requests.cpu" => "500m",
      "requests.memory" => "1Gi",
      "limits.memory" => "2Gi",
      "pods" => "6"
    },
    given_quota: %{
      "requests.cpu" => "500m",
      "requests.memory" => "1Gi",
      "limits.memory" => "2Gi",
      "pods" => "6"
    },
    limits: [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi", "ephemeral-storage" => "64Mi"},
        "default" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"},
        "max" => %{"memory" => "1Gi", "ephemeral-storage" => "1Gi"}
      }
    ]
  }

  @fields %{
    "defaultHours" => :default_hours,
    "maxHours" => :max_hours,
    "perApplication" => :per_application,
    "perInstallation" => :per_installation
  }

  # Nobody needs an environment for longer than a year at once, and a bound keeps a date in range.
  @longest_hours 24 * 366

  @typedoc """
  The settings: whole numbers from 1, and the quota, limits and ceiling. `quota` is filled with the
  ceiling's keys, as a namespace gets it; `given_quota` is the chart's as it named it, which an
  environment's spec copies, so a key only the ceiling names follows the ceiling (#586).
  """
  @type t :: %{
          default_hours: pos_integer(),
          max_hours: pos_integer(),
          per_application: pos_integer(),
          per_installation: pos_integer(),
          quota: Quota.quota(),
          given_quota: Quota.quota(),
          limits: Quota.limits(),
          ceiling: Quota.quota()
        }

  @doc "The installation's settings, as `Ehos.Environments.Settings` reads them."
  @spec settings() :: t()
  def settings, do: Settings.current().ephemeral()

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `settings:`, what `EHOS_EPHEMERAL` gives over the chart's defaults,
  or the defaults when it is unset. A ceiling it does not give is `production_quota`, as the
  chart's is. Raises `ArgumentError` on settings `settings/2` refuses.
  """
  @spec from_env!(%{String.t() => String.t()}, Quota.quota()) :: [settings: t()]
  def from_env!(env, production_quota) do
    # Unset is the chart's defaults, read as given ones are, so the quota is filled as a namespace
    # gets it.
    case settings(env["EHOS_EPHEMERAL"] || "{}", production_quota) do
      {:ok, given} -> [settings: Map.merge(@defaults, given)]
      {:error, message} -> raise ArgumentError, "EHOS_EPHEMERAL: #{message}"
    end
  end

  @doc """
  Reads `EHOS_EPHEMERAL`. Refused, with a sentence for the log, unless it is a JSON object whose
  known fields are whole numbers from 1, the hours at most #{@longest_hours}, and the default at
  most the maximum; whose ceiling, `production_quota` when it gives none, is an object of
  quantities, whose quota is held to it and whose limits are a container's, within the quota.
  """
  @spec settings(String.t(), Quota.quota()) :: {:ok, map()} | {:error, String.t()}
  def settings(json, production_quota) when is_binary(json) do
    with {:ok, object} when is_map(object) <- Jason.decode(json),
         {:ok, given} <- fields(object),
         {:ok, given} <- resources(object, given, production_quota),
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

  # D-98: as the operator holds them (`Ehos.Cluster.Quota.settings/3`).
  defp resources(object, given, production_quota) do
    case Quota.settings(
           Map.get(object, "ceiling", production_quota),
           Map.get(object, "quota", @defaults.quota),
           Map.get(object, "limits", @defaults.limits)
         ) do
      {:ok, resources} ->
        given_quota = Quota.normalized(Map.get(object, "quota", @defaults.quota))
        {:ok, given |> Map.merge(resources) |> Map.put(:given_quota, given_quota)}

      {:error, why} when is_map_key(object, "ceiling") ->
        {:error, "the ephemeral #{why}"}

      {:error, why} ->
        {:error,
         "the ephemeral #{why}; the ceiling, which EHOS_EPHEMERAL leaves out, is production's " <>
           "quota (EHOS_ENVIRONMENT_QUOTA)"}
    end
  end

  @doc """
  The quota an ephemeral environment made from a template gets: the template's, key by key, over
  the installation's as the chart named it; `{:error, sentence}` when the result is above the
  ceiling. A key only the ceiling names is left out, for the operator to fill with the ceiling's
  value at every reconcile, so it follows the ceiling, as in an environment made before the key
  was added (#586).
  """
  @spec quota(Quota.quota() | nil) :: {:ok, Quota.quota()} | {:error, String.t()}
  def quota(template_quota) do
    %{given_quota: default, ceiling: ceiling} = settings()
    merged = Map.merge(default, Quota.normalized(template_quota || %{}))

    case Quota.check(merged, ceiling) do
      :ok -> {:ok, merged}
      error -> error
    end
  end

  @doc """
  The limits an ephemeral environment made from a template gets: the template's, with the
  installation's for each resource they name nowhere (`Ehos.Cluster.Quota.filled_limits/2`), or the
  installation's; `{:error, sentence}` when they are not a container's, within `quota` filled
  with the ceiling's keys, as the namespace gets it.
  """
  @spec limits(Quota.limits() | nil, Quota.quota()) ::
          {:ok, Quota.limits()} | {:error, String.t()}
  def limits(template_limits, quota) do
    %{limits: installation, ceiling: ceiling} = settings()

    limits =
      (template_limits || installation)
      |> Quota.normalized_limits()
      |> Quota.filled_limits(installation)

    case Quota.check_limits(limits, Quota.filled(quota, ceiling)) do
      :ok -> {:ok, limits}
      error -> error
    end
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

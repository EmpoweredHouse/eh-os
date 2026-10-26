defmodule Ehos.Environments.Quotas do
  @moduledoc """
  The quota and limits each environment's namespace holds, as the governance plane counts a
  deployment against them (D-143): an ephemeral environment's are its own, filled with the chart's
  ephemeral ceiling and limits as the operator fills them (D-98, `Ehos.Environments.Ephemeral`);
  every other environment's are the chart's `environments.quota` and `environments.limits`, which
  the operator writes into its namespace (D-55).

  The chart gives the latter as `EHOS_ENVIRONMENT_QUOTA`, a JSON object `{"quota", "limits"}`,
  held as the operator holds them (`Ehos.Cluster.Quota`). Without it, as from a chart before it,
  the chart's defaults. Read when the governance plane starts, which refuses to start on anything
  else, as it does on `EHOS_EPHEMERAL`.
  """

  alias Ehos.Cluster.{Quantity, Quota}
  alias Ehos.Environments.{Environment, Ephemeral, Template}
  alias Ehos.Repo

  # The chart's defaults (deploy/charts/ehos/values.yaml), which a test's settings and an older
  # chart's lack.
  @defaults %{
    quota: %{
      "requests.cpu" => "2",
      "requests.memory" => "4Gi",
      "limits.memory" => "8Gi",
      "requests.ephemeral-storage" => "2Gi",
      "limits.ephemeral-storage" => "20Gi",
      "pods" => "20"
    },
    limits: [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi", "ephemeral-storage" => "64Mi"},
        "default" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"},
        "max" => %{"memory" => "2Gi", "ephemeral-storage" => "2Gi"}
      }
    ]
  }

  @typedoc "Production's quota and limits."
  @type settings :: %{quota: Quota.quota(), limits: Quota.limits()}

  @typedoc """
  What an environment's namespace holds: its quota, its limits, and whose they are, as a refusal
  names them: "the quota of <environment>, <where it came from>".
  """
  @type t :: %{quota: Quota.quota(), limits: Quota.limits(), whose: String.t()}

  @doc "Production's quota and limits: what the chart gave, or its defaults."
  @spec settings() :: settings()
  def settings do
    given = :ehos |> Application.get_env(__MODULE__, []) |> Keyword.get(:settings, %{})
    Map.merge(@defaults, given)
  end

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`:
  `settings:` from `EHOS_ENVIRONMENT_QUOTA`, or nothing when it is unset. Raises `ArgumentError`
  on settings `settings/1` refuses.
  """
  @spec from_env!(%{String.t() => String.t()}) :: keyword()
  def from_env!(env) do
    case env["EHOS_ENVIRONMENT_QUOTA"] do
      nil ->
        []

      json ->
        case settings(json) do
          {:ok, settings} -> [settings: settings]
          {:error, message} -> raise ArgumentError, "EHOS_ENVIRONMENT_QUOTA: #{message}"
        end
    end
  end

  @doc """
  Reads `EHOS_ENVIRONMENT_QUOTA`. Refused, with a sentence for the log, unless it is a JSON object
  whose `quota` is an object of quantities and whose `limits` are a container's, within it.
  """
  @spec settings(String.t()) :: {:ok, settings()} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    with {:ok, %{"quota" => quota, "limits" => limits}} <- Jason.decode(json),
         quota = Quota.normalized(quota),
         limits = Quota.normalized_limits(limits),
         :ok <- held(Quota.check(quota, quota), "quota"),
         :ok <- held(Quota.check_limits(limits, quota), "limits") do
      {:ok, %{quota: quota, limits: limits}}
    else
      {:error, message} when is_binary(message) ->
        {:error, message}

      _other ->
        {:error, "production's quota and limits are not a JSON object of quota and limits"}
    end
  end

  defp held(:ok, _field), do: :ok
  defp held({:error, why}, field), do: {:error, "the environments' #{field}: #{why}"}

  @doc """
  What `environment`'s namespace holds: an ephemeral one's quota and limits filled with the chart's
  ephemeral ceiling and limits, each key it shares with the ceiling at the lower of the two, so a
  ceiling lowered under it narrows what a deployment may use at once (D-143), or the chart's
  ephemeral ones when it has none of its own; any other's, the chart's for every environment that
  is not ephemeral.
  """
  @spec of(Environment.t()) :: t()
  def of(%Environment{type: :ephemeral, quota: quota} = environment) when is_map(quota) do
    ephemeral = Ephemeral.settings()

    limits =
      (environment.limits || [])
      |> Quota.normalized_limits()
      |> Quota.filled_limits(ephemeral.limits)

    %{
      quota:
        quota |> Quota.normalized() |> Quota.filled(ephemeral.ceiling) |> lower(ephemeral.ceiling),
      limits: limits,
      whose: whose(environment)
    }
  end

  def of(%Environment{type: :ephemeral} = environment) do
    ephemeral = Ephemeral.settings()
    %{quota: ephemeral.quota, limits: ephemeral.limits, whose: whose(environment)}
  end

  def of(%Environment{} = environment) do
    settings = settings()
    %{quota: settings.quota, limits: settings.limits, whose: whose(environment)}
  end

  # Each key at the lower of its value and the ceiling's; a value that is not a quantity is left
  # for the operator to refuse.
  defp lower(quota, ceiling) do
    Map.new(quota, fn {key, value} ->
      with %{^key => most} <- ceiling,
           {:ok, amount} <- Quantity.millicores(value),
           {:ok, bound} <- Quantity.millicores(most),
           true <- amount > bound do
        {key, most}
      else
        _within -> {key, value}
      end
    end)
  end

  defp whose(%Environment{type: :ephemeral, name: name, template_id: id}) when is_binary(id) do
    case Repo.get(Template, id) do
      %Template{name: template} -> "the quota of #{name}, from template #{template}"
      nil -> "the quota of #{name}, from its template"
    end
  end

  defp whose(%Environment{type: :ephemeral, name: name}),
    do: "the quota of #{name}, the installation's for ephemeral environments"

  defp whose(%Environment{name: name}),
    do: "the quota of #{name}, the installation's for every environment that is not ephemeral"
end

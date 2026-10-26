defmodule Ehos.Environments.Quotas do
  @moduledoc """
  The quota and limits each environment's namespace holds, as the governance plane counts a
  deployment against them (D-143), and as the operator writes them into it
  (`Ehos.Operator.Environment.resources/2`):

    * an ephemeral environment's are its own, filled with the chart's ephemeral ceiling and limits
      (D-98, `Ehos.Environments.Ephemeral`);
    * every other environment's are its own, set through EHOS, merged over the chart's
      `environments.quota` and `environments.limits`, or the chart's alone (D-55, D-143).

  Each is held to its ceiling as the operator holds it: a key above it at the ceiling's value, and
  the limits within that quota (`Ehos.Cluster.Quota.applied/3`).

  The chart gives the production settings as `EHOS_ENVIRONMENT_QUOTA`, a JSON object
  `{"quota", "limits", "ceiling"}`, held as the operator holds them (`Ehos.Cluster.Quota`); a chart
  before D-143 gives no ceiling, which is then the quota. Without it, as from a chart before it,
  the chart's defaults. Read when the governance plane starts, which refuses to start on anything
  else, as it does on `EHOS_EPHEMERAL`.
  """

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.{Environment, Ephemeral, Template}
  alias Ehos.Repo

  # The chart's defaults (deploy/charts/ehos/values.yaml), which a test's settings and an older
  # chart's lack: an empty ceiling is the quota.
  @quota %{
    "requests.cpu" => "2",
    "requests.memory" => "4Gi",
    "limits.memory" => "8Gi",
    "requests.ephemeral-storage" => "2Gi",
    "limits.ephemeral-storage" => "20Gi",
    "pods" => "20"
  }

  @defaults %{
    quota: @quota,
    ceiling: @quota,
    limits: [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi", "ephemeral-storage" => "64Mi"},
        "default" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"},
        "max" => %{"memory" => "2Gi", "ephemeral-storage" => "2Gi"}
      }
    ]
  }

  @typedoc """
  Production's quota and limits, and the ceiling an environment's own quota is held to, which
  names every key the quota does.
  """
  @type settings :: %{quota: Quota.quota(), limits: Quota.limits(), ceiling: Quota.quota()}

  @typedoc """
  What an environment's namespace holds: its quota, its limits, and whose they are, as a refusal
  names them: "the quota of <environment>, <where it came from>".
  """
  @type t :: %{quota: Quota.quota(), limits: Quota.limits(), whose: String.t()}

  @doc "Production's quota, limits and ceiling: what the chart gave, or its defaults."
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
  whose `quota` is an object of quantities, whose `ceiling`, if any, is one the quota is within, and
  whose `limits` are a container's, within the quota. A key the ceiling leaves out is held at the
  quota's value, as the chart holds it.
  """
  @spec settings(String.t()) :: {:ok, settings()} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    with {:ok, %{"quota" => quota, "limits" => limits} = given} <- Jason.decode(json),
         quota = Quota.normalized(quota),
         limits = Quota.normalized_limits(limits),
         :ok <- held(Quota.check(quota, quota), "quota"),
         ceiling = Quota.normalized(Map.get(given, "ceiling", %{})),
         :ok <- held(is_map(ceiling) || {:error, "is not an object"}, "ceiling"),
         ceiling = Quota.filled(ceiling, quota),
         :ok <- held(Quota.check(ceiling, ceiling), "ceiling"),
         :ok <- held(Quota.check(quota, ceiling), "quota"),
         :ok <- held(Quota.check_limits(limits, quota), "limits") do
      {:ok, %{quota: quota, limits: limits, ceiling: ceiling}}
    else
      {:error, message} when is_binary(message) ->
        {:error, message}

      _other ->
        {:error, "production's quota and limits are not a JSON object of quota and limits"}
    end
  end

  defp held(true, _field), do: :ok
  defp held(:ok, _field), do: :ok
  defp held({:error, why}, field), do: {:error, "the environments' #{field}: #{why}"}

  @doc """
  `:ok` when `quota` and `limits`, an environment's own (D-143), merged over the chart's are within
  `environments.ceiling`, naming only keys it names, and the limits a container's within that
  quota; otherwise `{:error, field, sentence}`, `field` being `:quota` or `:limits`. Nil is the
  chart's.
  """
  @spec check_own(term(), term()) :: :ok | {:error, :quota | :limits, String.t()}
  def check_own(quota, limits) do
    settings = settings()

    with {:quota, true} <- {:quota, is_map(quota || %{}) || {:error, "is not an object"}},
         merged = Map.merge(settings.quota, Quota.normalized(quota || %{})),
         {:quota, :ok} <- {:quota, Quota.check(merged, settings.ceiling)},
         limits =
           (limits || []) |> Quota.normalized_limits() |> Quota.filled_limits(settings.limits),
         {:limits, :ok} <- {:limits, Quota.check_limits(limits, merged)} do
      :ok
    else
      {field, {:error, why}} -> {:error, field, why}
    end
  end

  @doc """
  What `environment`'s namespace holds, as the operator writes it (`Ehos.Operator.Environment`):

    * an ephemeral one's quota and limits filled with the chart's ephemeral ceiling and limits, or
      the chart's ephemeral ones when it has none of its own;
    * any other's own quota merged over the chart's, and its own limits over the chart's for each
      resource they name, or the chart's alone.

  Each held to its ceiling as the operator holds it (D-143): a quota above a ceiling lowered under
  it is counted at the ceiling's values, and its `whose` says so.
  """
  @spec of(Environment.t()) :: t()
  def of(%Environment{type: :ephemeral, quota: quota} = environment) when is_map(quota) do
    ephemeral = Ephemeral.settings()

    limits =
      (environment.limits || [])
      |> Quota.normalized_limits()
      |> Quota.filled_limits(ephemeral.limits)

    quota
    |> Quota.normalized()
    |> Quota.filled(ephemeral.ceiling)
    |> held(limits, ephemeral.ceiling, environment)
  end

  def of(%Environment{type: :ephemeral} = environment) do
    ephemeral = Ephemeral.settings()
    %{quota: ephemeral.quota, limits: ephemeral.limits, whose: whose(environment)}
  end

  def of(%Environment{} = environment) do
    settings = settings()

    limits =
      (environment.limits || [])
      |> Quota.normalized_limits()
      |> Quota.filled_limits(settings.limits)

    settings.quota
    |> Map.merge(Quota.normalized(environment.quota || %{}))
    |> held(limits, settings.ceiling, environment)
  end

  defp held(quota, limits, ceiling, environment) do
    {quota, limits, held} = Quota.applied(quota, limits, ceiling)

    whose =
      if held == [],
        do: whose(environment),
        else: "#{whose(environment)}, held to the installation's ceiling"

    %{quota: quota, limits: limits, whose: whose}
  end

  defp whose(%Environment{type: :ephemeral, name: name, template_id: id}) when is_binary(id) do
    case Repo.get(Template, id) do
      %Template{name: template} -> "the quota of #{name}, from template #{template}"
      nil -> "the quota of #{name}, from its template"
    end
  end

  defp whose(%Environment{type: :ephemeral, name: name}),
    do: "the quota of #{name}, the installation's for ephemeral environments"

  defp whose(%Environment{name: name, quota: quota, limits: limits})
       when is_map(quota) or is_list(limits),
       do: "the quota of #{name}, its own"

  defp whose(%Environment{name: name}),
    do: "the quota of #{name}, the installation's for every environment that is not ephemeral"
end

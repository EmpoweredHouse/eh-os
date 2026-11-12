defmodule Ehos.Environments.Quotas do
  @moduledoc """
  The quota and limits each environment's namespace holds, as the governance plane counts a
  deployment against them (D-143), and as the operator writes them into it
  (`Ehos.Operator.Environment.resources/2`):

    * an ephemeral environment's are its own, filled with the chart's ephemeral ceiling and limits
      (`Ehos.Environments.Ephemeral`);
    * every other environment's are its own, set through EHOS, merged over the chart's
      `environments.quota` and `environments.limits`, or the chart's alone.

  Each is held to its ceiling as the operator holds it: a key above it at the ceiling's value, and
  the limits within that quota (`Ehos.Cluster.Quota.applied/3`).

  The chart gives the production settings as `EHOS_ENVIRONMENT_QUOTA`, a JSON object
  `{"quota", "limits", "ceiling"}`, held as the operator holds them (`Ehos.Cluster.Quota`); an
  older chart gives no ceiling, which is then the quota. Without it, as from an older chart still,
  the chart's defaults. Read when the governance plane starts, which refuses to start on anything
  else, as it does on `EHOS_EPHEMERAL`.
  """

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.{Environment, Ephemeral, Settings, Template}
  alias Ehos.Repo

  # The chart's defaults (deploy/charts/ehos/values.yaml), for a chart that gives none: an empty
  # ceiling is the quota.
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
  Where an environment's quota and limits come from, which says who can change them:

    * `:own`, set through EHOS for an environment that is not ephemeral;
    * `:installation`, the chart's for every environment that is not ephemeral;
    * `{:template, name}`, copied from the environment template `name` when the ephemeral
      environment was made;
    * `:ephemeral_installation`, the chart's for an ephemeral environment of no template.
  """
  @type source :: :own | :installation | {:template, String.t()} | :ephemeral_installation

  @typedoc """
  What an environment's namespace holds: its quota, its limits, the ceiling they are held to, where
  they come from, and whose they are, as a refusal names them: "the quota of <environment>, <where
  it came from>". `set` is the quota as its source sets it, before the ceiling holds it, with only
  the keys the source names: a key it does not name follows the ceiling.
  """
  @type t :: %{
          quota: Quota.quota(),
          limits: Quota.limits(),
          ceiling: Quota.quota(),
          set: Quota.quota(),
          source: source(),
          whose: String.t()
        }

  @doc "Production's quota, limits and ceiling, as `Ehos.Environments.Settings` reads them."
  @spec settings() :: settings()
  def settings, do: Settings.current().quotas()

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`:
  `settings:` from `EHOS_ENVIRONMENT_QUOTA`, or the chart's defaults when it is unset. Raises
  `ArgumentError` on settings `settings/1` refuses.
  """
  @spec from_env!(%{String.t() => String.t()}) :: [settings: settings()]
  def from_env!(env) do
    case env["EHOS_ENVIRONMENT_QUOTA"] do
      nil ->
        [settings: @defaults]

      json ->
        [settings: settings!(json)]
    end
  end

  defp settings!(json) do
    case settings(json) do
      {:ok, settings} -> settings
      {:error, message} -> raise ArgumentError, "EHOS_ENVIRONMENT_QUOTA: #{message}"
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
         # An environment's own quota is filled with the keys only the ceiling names (D-143), so
         # the limits give a default for those too (#1013's review).
         :ok <- held(Quota.check_limits(limits, ceiling), "limits") do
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

    {merged, limits} =
      Quota.own(quota, limits, settings.quota, settings.limits, settings.ceiling)

    with {:quota, true} <- {:quota, is_map(merged) || {:error, "is not an object"}},
         {:quota, :ok} <- {:quota, Quota.check(merged, settings.ceiling)},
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

    quota
    |> Quota.own(environment.limits, %{}, ephemeral.limits, ephemeral.ceiling)
    |> held(ephemeral.ceiling, set(quota, %{}), environment)
  end

  def of(%Environment{type: :ephemeral} = environment) do
    ephemeral = Ephemeral.settings()
    source = source(environment)

    %{
      quota: ephemeral.quota,
      limits: ephemeral.limits,
      ceiling: ephemeral.ceiling,
      set: ephemeral.given_quota,
      source: source,
      whose: whose(environment.name, source)
    }
  end

  def of(%Environment{} = environment) do
    settings = settings()

    environment.quota
    |> Quota.own(environment.limits, settings.quota, settings.limits, settings.ceiling)
    |> held(settings.ceiling, set(environment.quota, settings.quota), environment)
  end

  # The quota `own` sets over `base`, merged as `Quota.own/5` merges it, with no ceiling to fill it
  # from.
  defp set(own, base), do: own |> Quota.own([], base, [], %{}) |> elem(0)

  defp held({quota, limits}, ceiling, set, environment) do
    {quota, limits, held, _dropped} = Quota.applied(quota, limits, ceiling)
    source = source(environment)
    whose = whose(environment.name, source)

    %{
      quota: quota,
      limits: limits,
      ceiling: ceiling,
      set: set,
      source: source,
      whose: if(held == [], do: whose, else: "#{whose}, held to the installation's ceiling")
    }
  end

  # A template's row is kept when it is removed, and an environment's reference to it restricts its
  # deletion.
  # Only before D-98 could an ephemeral environment have no quota of its own, and then it holds the
  # chart's, read at each check, whatever its template.
  defp source(%Environment{type: :ephemeral, quota: nil}), do: :ephemeral_installation

  defp source(%Environment{type: :ephemeral, template_id: id}) when is_binary(id),
    do: {:template, Repo.get!(Template, id).name}

  defp source(%Environment{type: :ephemeral}), do: :ephemeral_installation

  defp source(%Environment{quota: quota, limits: limits}) when is_map(quota) or is_list(limits),
    do: :own

  defp source(%Environment{}), do: :installation

  defp whose(name, {:template, template}), do: "the quota of #{name}, from template #{template}"

  defp whose(name, :ephemeral_installation),
    do: "the quota of #{name}, the installation's for ephemeral environments"

  defp whose(name, :own), do: "the quota of #{name}, its own"

  defp whose(name, :installation),
    do: "the quota of #{name}, the installation's for every environment that is not ephemeral"
end

defmodule Ehos.Cluster.Room do
  @moduledoc """
  What a pod takes of its namespace's quota, and whether a deployment fits (D-143).

  A container's resources are what it names, and for what it leaves out the `LimitRange`'s
  defaults, as the API server gives them: a limit it does not name is the limits' default, a
  request it does not name is its own limit when it names one, or else the limits' default
  request (`SetDefaults_LimitRangeItem`, `Ehos.Cluster.Quota.container_defaults/1`). A workload's
  migration and seed ask for what its serving container does, so its pod takes what that one
  container takes; a pod is counted once under `pods`.

  An amount is a whole number of thousandths of its unit, millicores or millibytes or a thousandth
  of a pod, as `Ehos.Cluster.Quantity.millicores/1` reads every quantity, so every key compares
  with its quota's value alike. A quota's bare `cpu`, `memory` and `ephemeral-storage` bound
  requests, as `requests.*` do.

  A deployment fits when the steady state, one pod of each application in force in the
  environment, the new version in place of the one it replaces, and room for one more pod, the
  largest of the steady state's, the one being replaced and the grants Job, key by key, are within
  every key the quota bounds: a rollout runs the old and the new pod together (`maxSurge: 1`), and
  the grants Job runs beside the pod in force before the rollout starts.
  """

  alias Ehos.Cluster.{Quantity, Quota}

  @resources ~w(cpu memory ephemeral-storage)
  @keys for scope <- ~w(requests limits), resource <- @resources, do: "#{scope}.#{resource}"

  # The Job that grants a binding's runtime role its schema (`Ehos.Operator.Binding`), which runs
  # in the environment's namespace before a workload's rollout.
  @grants_job %{
    "requests" => %{"cpu" => "50m", "memory" => "128Mi"},
    "limits" => %{"memory" => "256Mi"}
  }

  @typedoc "A container's `resources`: `requests` and `limits`, each a resource to a quantity."
  @type resources :: %{optional(String.t()) => %{optional(String.t()) => String.t()}}

  @typedoc "What a pod takes: each key it counts under, to an amount in thousandths."
  @type footprint :: %{String.t() => non_neg_integer()}

  @typedoc "A key a deployment does not fit: what it would need there, and the quota's bound."
  @type shortfall :: %{key: String.t(), needed: String.t(), quota: String.t()}

  @doc "The grants Job's container `resources`, which the operator writes and the room counts."
  @spec grants_job() :: resources()
  def grants_job, do: @grants_job

  @doc """
  The `resources` a workload's container names for `compute`, `%{"cpu" => …, "memory" => …}` with
  either key left out, or nil: `cpu` a request, `memory` a request and a limit (D-143).

      iex> Ehos.Cluster.Room.compute_resources(%{"cpu" => "250m", "memory" => "1Gi"})
      %{"requests" => %{"cpu" => "250m", "memory" => "1Gi"}, "limits" => %{"memory" => "1Gi"}}
  """
  @spec compute_resources(%{optional(String.t()) => String.t()} | nil) :: resources()
  def compute_resources(nil), do: %{}

  def compute_resources(compute) do
    requests = Map.take(compute, ["cpu", "memory"])

    case compute do
      %{"memory" => memory} -> %{"requests" => requests, "limits" => %{"memory" => memory}}
      _no_memory -> %{"requests" => requests}
    end
  end

  @doc """
  What a container naming `resources` is given in a namespace with `limits`, as the API server
  defaults it: `%{"requests" => …, "limits" => …}`, each resource it names or the limits give.
  """
  @spec given(resources(), Quota.limits()) :: resources()
  def given(resources, limits) do
    defaults = Quota.container_defaults(limits)
    named_requests = Map.get(resources, "requests", %{})
    named_limits = Map.get(resources, "limits", %{})

    limits_given = Map.merge(Map.get(defaults, "default", %{}), named_limits)

    requests_given =
      defaults
      |> Map.get("defaultRequest", %{})
      |> Map.merge(named_limits)
      |> Map.merge(named_requests)

    %{"requests" => requests_given, "limits" => limits_given}
  end

  @doc "What a pod whose one container is given `given` takes, `pods` counted once."
  @spec footprint(resources()) :: footprint()
  def footprint(given) do
    for scope <- ~w(requests limits),
        {resource, value} <- Map.get(given, scope, %{}),
        resource in @resources,
        {:ok, amount} <- [Quantity.millicores(value)],
        into: %{"pods" => 1000},
        do: {"#{scope}.#{resource}", amount}
  end

  @doc """
  The keys `quota` bounds that the steady state, `steady`, with room for one more pod, the largest
  of `steady` and `extra` key by key, does not fit, each with what it would need and the bound;
  empty when it fits. Keys a pod takes nothing of, such as `services`, are not counted.
  """
  @spec shortfalls(Quota.quota(), [footprint()], [footprint()]) :: [shortfall()]
  def shortfalls(quota, steady, extra) do
    for {key, bound} <- Enum.sort(quota),
        counted = counted_as(key),
        counted != nil,
        {:ok, most} <- [Quantity.millicores(bound)],
        needed = sum(steady, counted) + largest(steady ++ extra, counted),
        needed > most,
        do: %{key: key, needed: said(counted, needed), quota: bound}
  end

  @doc """
  Why a container given `given` cannot be one in a namespace with `limits`, a sentence for each
  resource: a limit above the limits' `max`, a request below their `min`, or a request above its
  own limit, as when the limits' default gives a CPU limit below the CPU it asks for. Empty when it
  can be.
  """
  @spec refusals(resources(), Quota.limits()) :: [String.t()]
  def refusals(given, limits) do
    defaults = Quota.container_defaults(limits)
    requests = Map.get(given, "requests", %{})
    limits_given = Map.get(given, "limits", %{})

    for resource <- @resources,
        reason <- [
          above(limits_given[resource], get_in(defaults, ["max", resource]), resource),
          below(requests[resource], get_in(defaults, ["min", resource]), resource),
          over_limit(requests[resource], limits_given[resource], resource)
        ],
        reason != nil,
        do: reason
  end

  defp above(value, max, resource) do
    if more?(value, max),
      do: "#{resource} #{value} is more than the most one container may have there, #{max}"
  end

  defp below(value, min, resource) do
    if more?(min, value),
      do: "#{resource} #{value} is less than the least one container may ask for there, #{min}"
  end

  defp over_limit(request, limit, resource) do
    if more?(request, limit),
      do: "#{resource} #{request} is more than the #{limit} limit every container is given there"
  end

  defp more?(a, b) when is_binary(a) and is_binary(b) do
    with {:ok, a} <- Quantity.millicores(a), {:ok, b} <- Quantity.millicores(b), do: a > b
  end

  defp more?(_a, _b), do: false

  # The key a quota bounds, as a footprint counts it.
  defp counted_as("pods"), do: "pods"
  defp counted_as(key) when key in @keys, do: key
  defp counted_as(resource) when resource in @resources, do: "requests.#{resource}"
  defp counted_as(_other), do: nil

  defp sum(footprints, key), do: footprints |> Enum.map(&Map.get(&1, key, 0)) |> Enum.sum()

  defp largest(footprints, key),
    do: footprints |> Enum.map(&Map.get(&1, key, 0)) |> Enum.max(fn -> 0 end)

  # An amount as a person reads it: CPU in cores or millicores, bytes in the largest binary unit
  # that divides them, pods as a count.
  defp said("pods", amount), do: Integer.to_string(div(amount, 1000))

  defp said("requests.cpu", amount), do: cpu(amount)
  defp said("limits.cpu", amount), do: cpu(amount)
  defp said(_bytes, amount), do: bytes(div(amount, 1000))

  defp cpu(millicores) when rem(millicores, 1000) == 0,
    do: Integer.to_string(div(millicores, 1000))

  defp cpu(millicores), do: "#{millicores}m"

  defp bytes(bytes) do
    Enum.find_value([{"Gi", 30}, {"Mi", 20}, {"Ki", 10}], Integer.to_string(bytes), fn {unit,
                                                                                        power} ->
      size = Integer.pow(2, power)
      if bytes > 0 and rem(bytes, size) == 0, do: "#{div(bytes, size)}#{unit}"
    end)
  end
end

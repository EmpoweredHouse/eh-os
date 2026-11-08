defmodule Ehos.Cluster.Room do
  @moduledoc """
  What a pod takes of its namespace's quota, and whether a deployment fits (D-143).

  A container's resources are what it names, and for what it leaves out the `LimitRange`'s
  defaults, as the API server gives them: a limit it does not name is the limits' default, a
  request it does not name is its own limit when it names one, or else the limits' default
  request (`SetDefaults_LimitRangeItem`, `Ehos.Cluster.Quota.container_defaults/1`). A workload's
  migration and seed ask for what its serving container does, so its pod takes what that one
  container takes; a pod is counted once under `pods`.

  An amount is a whole number in its key's unit: millicores of CPU, bytes of memory and of disk, and
  pods, as `Ehos.Cluster.Quantity` reads each within a signed 64-bit number. A quota's bare `cpu`,
  `memory` and `ephemeral-storage` bound requests, as `requests.*` do.

  A deployment fits when the steady state, one pod of each application in force in the
  environment, the new version in place of what it replaces, and room for one more pod, the largest
  of the steady state's, the deployments in force it may replace and the grants Job, key by key,
  are within every key the quota bounds: a rollout runs the old and the new pod together
  (`maxSurge: 1`), and the grants Job runs beside the pod in force before the rollout starts.
  An application with several deployments in force counts at the largest, key by key
  (`largest/1`), since any of them may be the one running.

  What a pod takes is rounded up to a whole unit, and a quota's bound down, so a fraction of a unit
  never makes a pod Kubernetes would refuse look as if it fits; a container is compared with its
  limits exactly. `Ehos.Cluster.Quota` and `Ehos.Cluster.Quantity.exact/1` take a value only within
  a signed 64-bit number of thousandths, so a memory value above about 8 PiB is not a quantity to
  them.
  """

  alias Ehos.Cluster.{Quantity, Quota}

  @resources ~w(cpu memory ephemeral-storage)
  @keys for scope <- ~w(requests limits), resource <- @resources, do: "#{scope}.#{resource}"

  # A Job the operator runs as a schema's owner in the environment's namespace (`Ehos.Operator.Binding`):
  # the one that grants the runtime role its schema before a workload's rollout, which the room
  # counts, and the one that reclaims an ephemeral environment's data as it is taken down, which
  # runs when no rollout does.
  @grants_job %{
    "requests" => %{"cpu" => "50m", "memory" => "128Mi"},
    "limits" => %{"memory" => "256Mi"}
  }

  @typedoc "A container's `resources`: `requests` and `limits`, each a resource to a quantity."
  @type resources :: %{optional(String.t()) => %{optional(String.t()) => String.t()}}

  @typedoc "What a pod takes: each key it counts under, to an amount in that key's unit."
  @type footprint :: %{String.t() => non_neg_integer()}

  @typedoc "A key a deployment does not fit: what it would need there, and the quota's bound."
  @type shortfall :: %{key: String.t(), needed: String.t(), quota: String.t()}

  @doc """
  The container `resources` of the Jobs the operator runs as a schema's owner, the grants and the
  reclaim Job: what the room counts for the grants Job beside a rollout.
  """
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

  def compute_resources(compute) when is_map(compute) do
    # Only what reads as a quantity is named; anything else takes the limits' default, as a key
    # left out does.
    requests =
      for {resource, value} <- Map.take(compute, ["cpu", "memory"]),
          match?({:ok, _amount}, amount(resource, value)),
          into: %{},
          do: {resource, value}

    case requests do
      %{"memory" => memory} -> %{"requests" => requests, "limits" => %{"memory" => memory}}
      _no_memory -> %{"requests" => requests}
    end
  end

  def compute_resources(_other), do: %{}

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
        {:ok, amount} <- [amount(resource, value, :ceiling)],
        into: %{"pods" => 1},
        do: {"#{scope}.#{resource}", amount}
  end

  @doc "Of several pods' footprints, the largest of each key, which none of them takes more of."
  @spec largest([footprint()]) :: footprint()
  def largest(footprints),
    do: Enum.reduce(footprints, %{}, &Map.merge(&2, &1, fn _key, a, b -> max(a, b) end))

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
        {:ok, most} <- [amount(resource_of(counted), bound, :floor)],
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
    if more?(value, max, resource),
      do: "#{resource} #{value} is more than the most one container may have there, #{max}"
  end

  defp below(value, min, resource) do
    if more?(min, value, resource),
      do: "#{resource} #{value} is less than the least one container may ask for there, #{min}"
  end

  defp over_limit(request, limit, resource) do
    if more?(request, limit, resource),
      do: "#{resource} #{request} is more than the #{limit} limit every container is given there"
  end

  # Exactly, as Kubernetes compares a container with its limits (#1021); in whole units for a value
  # too large for thousandths, which only a byte count is.
  defp more?(a, b, resource) do
    case {Quantity.exact(a), Quantity.exact(b)} do
      {{:ok, a}, {:ok, b}} ->
        Decimal.gt?(a, b)

      _not_exact ->
        more_in_units?(a, b, resource)
    end
  end

  defp more_in_units?(a, b, resource) do
    case {amount(resource, a), amount(resource, b)} do
      {{:ok, a}, {:ok, b}} -> a > b
      _unreadable -> false
    end
  end

  # A value in its resource's unit: millicores of CPU, bytes otherwise, and a pod count. What a pod
  # takes is rounded up, and a quota's bound down, so a fraction of a unit never makes a pod Kubernetes
  # refuses look as if it fits (#1021).
  defp amount(resource, value, rounding \\ :half_up)
  defp amount("cpu", value, rounding), do: Quantity.millicores(value, rounding)
  defp amount("pods", value, rounding), do: Quantity.count(value, rounding)
  defp amount(_bytes, value, rounding), do: Quantity.bytes(value, rounding)

  defp resource_of("pods"), do: "pods"
  defp resource_of(key), do: key |> String.split(".") |> List.last()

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
  defp said("pods", amount), do: Integer.to_string(amount)
  defp said("requests.cpu", amount), do: cpu(amount)
  defp said("limits.cpu", amount), do: cpu(amount)
  defp said(_bytes, amount), do: bytes(amount)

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

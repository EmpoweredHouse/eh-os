defmodule Ehos.Cluster.Quota do
  @moduledoc """
  An environment's quota and limits, held to the installation's ceiling: an ephemeral one's to
  `environments.ephemeral.ceiling` (D-98), any other's own to `environments.ceiling` (D-143). The
  text below speaks of the ephemeral ones, and holds for both.

  A quota is a `ResourceQuota`'s `hard`: a map of a resource's name to a Kubernetes quantity
  (`"500m"`, `"2"`, `"1Gi"`). The ceiling is the most any ephemeral environment may get, and its
  keys are the only keys a quota may name: a key it does not bound could be given anything. A
  template's quota is merged over the chart's ephemeral quota, key by key, and the result is held
  to the ceiling.

  A key the ceiling names that a quota leaves out takes the ceiling's value (`filled/2`), so every
  bound the ceiling sets reaches every ephemeral namespace.

  Limits are a `LimitRange`'s `limits`, held to the shape the chart uses: items of type
  `Container`, with `defaultRequest`, `default`, `max` or `min`, each naming `cpu`, `memory` or
  `ephemeral-storage`, each a quantity. They are what the API server takes, `min` ≤ `defaultRequest` ≤ `default` ≤ `max` of
  each resource; what a container is given or may ask for is within the quota, `default` and `max`
  within its `limits.*`, `defaultRequest` and `min` within its `requests.*` (or the bare name),
  each as Kubernetes defaults it, a missing default from `max` and a missing default request from
  the default or `min`; and they give a default for each key of those the quota bounds, since the
  quota refuses a container naming none. A resource that limits name nowhere takes the
  installation's (`filled_limits/2`), as a quota takes the ceiling's keys.

  Limits give no container a CPU limit: no `cpu` under `default` or `max` (D-143).

  The governance plane refuses a template, an environment's own quota, and its own settings at
  start, with these. The operator holds an `EhosEnvironment`'s spec to them again, as a second
  check, clamping what is above the ceiling (`clamped/2`, `clamped_limits/2`) and refusing what is
  not a quantity.
  """

  alias Ehos.Cluster.Quantity

  @typedoc "A `ResourceQuota`'s `hard`: a resource's name to a quantity."
  @type quota :: %{String.t() => String.t()}

  @typedoc "A `LimitRange`'s `limits`."
  @type limits :: [map()]

  @kinds ~w(defaultRequest default max min)
  # #586: ephemeral-storage, the node's disk a container writes to, its scratch volume included.
  @resources ~w(cpu memory ephemeral-storage)

  # The kinds that give a container a limit, which for CPU EHOS never sets (D-143).
  @cpu_unlimited ~w(default max)

  # More keys than any quota or ceiling has reasons for, and a bound on what is checked.
  @max_keys 16

  # A limits item's `type` and its four kinds.
  @max_item_keys 5

  @doc "The kinds a limits item may give: `defaultRequest`, `default`, `max` and `min`."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc "The resources a limits item may name: `cpu`, `memory` and `ephemeral-storage`."
  @spec resources() :: [String.t()]
  def resources, do: @resources

  @doc """
  `quota` with each value as a string, as a `ResourceQuota` writes it: a number from JSON or a
  values file, such as `pods: 6` or `cpu: 0.5`, becomes `"6"` or `"0.5"`. Anything else is left
  for `check/2` to refuse.
  """
  @spec normalized(term()) :: term()
  def normalized(quota) when is_map(quota) and map_size(quota) <= @max_keys,
    do: Map.new(quota, fn {key, value} -> {key, quantity_text(value)} end)

  def normalized(other), do: other

  @doc "`limits` with each quantity as a string, as `normalized/1` writes a quota's."
  @spec normalized_limits(term()) :: term()
  def normalized_limits(limits) when is_list(limits) and length(limits) <= @max_keys,
    do: Enum.map(limits, &normalized_item/1)

  def normalized_limits(other), do: other

  defp normalized_item(item) when is_map(item) and map_size(item) <= @max_item_keys do
    Map.new(item, fn
      {"type", type} -> {"type", type}
      {kind, resources} -> {kind, normalized_resources(resources)}
    end)
  end

  defp normalized_item(item), do: item

  defp normalized_resources(resources)
       when is_map(resources) and map_size(resources) <= length(@resources),
       do: normalized(resources)

  defp normalized_resources(resources), do: resources

  defp quantity_text(value) when is_integer(value), do: Integer.to_string(value)
  defp quantity_text(value) when is_float(value), do: Float.to_string(value)
  defp quantity_text(value), do: value

  @doc """
  `ceiling`'s keys a quota leaves out, given the ceiling's values, under `quota`'s own: what a
  namespace gets is bounded on every key the ceiling bounds, so a key production's quota holds at
  `"0"`, such as `services.loadbalancers`, stays so in an ephemeral environment.
  """
  @spec filled(quota(), quota()) :: quota()
  def filled(quota, ceiling), do: Map.merge(ceiling, quota)

  @doc """
  `limits` with each resource they name nowhere given the installation's values for it, from
  `defaults`, in their first item: a resource added to the installation's limits later, such as
  `ephemeral-storage` (#586), reaches the limits of a template or an environment made before it,
  since a quota filled with the ceiling bounds it and refuses a container naming none. A resource
  `limits` name in any item is theirs alone, and empty limits are the installation's whole. Limits of
  another shape are left as they are, for `check_limits/2` to refuse.
  """
  @spec filled_limits(term(), limits()) :: term()
  def filled_limits([%{"type" => "Container"} = first | rest] = limits, defaults)
      when length(limits) <= @max_keys and is_list(defaults) do
    if Enum.all?(limits, &small?/1) do
      missing = @resources -- named(limits)

      first =
        for %{"type" => "Container"} = item <- defaults,
            {kind, resources} when kind in @kinds and is_map(resources) <- item,
            {resource, value} <- resources,
            resource in missing,
            reduce: first do
          first -> given(first, kind, resource, value)
        end

      [first | rest]
    else
      limits
    end
  end

  def filled_limits([], defaults) when is_list(defaults), do: defaults
  def filled_limits(limits, _defaults), do: limits

  # Of the shape `check_limits/2` takes, bounded before anything is read as it bounds them.
  defp small?(item) do
    is_map(item) and map_size(item) <= @max_item_keys and
      Enum.all?(item, fn
        {"type", _type} -> true
        {_kind, value} -> is_map(value) and map_size(value) <= length(@resources)
      end)
  end

  defp named(limits) do
    for item <- limits,
        {kind, %{} = resources} <- item,
        kind != "type",
        resource <- Map.keys(resources),
        uniq: true,
        do: resource
  end

  @doc """
  `:ok` when `quota` names only keys `ceiling` names, each a quantity at most the ceiling's;
  otherwise `{:error, sentence}`, naming the first key that is not, in the keys' order.
  """
  @spec check(term(), quota()) :: :ok | {:error, String.t()}
  def check(quota, ceiling) when is_map(quota) and map_size(quota) <= @max_keys do
    quota
    |> normalized()
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {key, value} -> refused(key, value, ceiling) end)
  end

  def check(quota, _ceiling) when is_map(quota), do: {:error, "names more than #{@max_keys} keys"}
  def check(_quota, _ceiling), do: {:error, "is not an object of quantities"}

  defp refused(key, value, ceiling) do
    with true <- is_map_key(ceiling, key) || {:error, "#{key} is not a key the ceiling names"},
         {:ok, amount} <- amount(value) || {:error, "#{key} is not a quantity"},
         {:ok, most} <-
           amount(ceiling[key]) || {:error, "#{key} is not a quantity in the ceiling"} do
      if Decimal.gt?(amount, most),
        do: {:error, "#{key} is more than the ceiling's #{ceiling[key]}"}
    end
  end

  # Exactly, in the quantity's unit, so cores, bytes and counts all compare, and a value a fraction
  # above a bound is above it, as Kubernetes holds it (#1021).
  defp amount(value) when is_binary(value) do
    case Quantity.exact(value) do
      {:ok, amount} -> if Decimal.negative?(amount), do: nil, else: {:ok, amount}
      :error -> nil
    end
  end

  defp amount(_value), do: nil

  @doc """
  `:ok` when `limits` are items of type `Container` with only `defaultRequest`, `default`, `max`
  and `min`, each naming only `cpu`, `memory` and `ephemeral-storage`, each a quantity, and no container's `max.memory`
  is more than `quota`'s `limits.memory`; otherwise `{:error, sentence}`.
  """
  @spec check_limits(term(), quota()) :: :ok | {:error, String.t()}
  def check_limits(limits, quota) when is_list(limits) and length(limits) <= @max_keys do
    Enum.find_value(limits, fn item -> item_refused(item, quota) || item_inconsistent(item) end) ||
      uncovered(limits, quota) || :ok
  end

  def check_limits(limits, _quota) when is_list(limits),
    do: {:error, "has more than #{@max_keys} items"}

  def check_limits(_limits, _quota), do: {:error, "is not a list"}

  # Bounded before anything is sorted or read, so a crafted item costs nothing to refuse.
  defp item_refused(%{"type" => "Container"} = item, _quota) when map_size(item) > @max_item_keys,
    do: {:error, "a container names more than #{Enum.join(@kinds, ", ")}"}

  defp item_refused(%{"type" => "Container"} = item, quota) do
    kinds = Map.delete(item, "type")

    Enum.find_value(Enum.sort(kinds), fn {kind, resources} ->
      cond do
        kind not in @kinds ->
          {:error, "a container's #{kind} is not one of #{Enum.join(@kinds, ", ")}"}

        not is_map(resources) ->
          {:error, "a container's #{kind} is not an object"}

        map_size(resources) > length(@resources) ->
          {:error, "a container's #{kind} names more than #{Enum.join(@resources, ", ")}"}

        true ->
          resources_refused(kind, resources)
      end
    end) || above_quota(item, quota)
  end

  defp item_refused(_item, _quota), do: {:error, "holds items of type Container only"}

  defp resources_refused(kind, resources) do
    Enum.find_value(Enum.sort(resources), fn {resource, value} ->
      cond do
        resource not in @resources ->
          {:error,
           "a container's #{kind}.#{resource} is not one of #{Enum.join(@resources, ", ")}"}

        amount(value) == nil ->
          {:error, "a container's #{kind}.#{resource} is not a quantity"}

        # D-143: no CPU limit, which a default or a max would give every container, and which
        # makes a pod asking for more CPU than it invalid (#1013).
        resource == "cpu" and kind in @cpu_unlimited ->
          {:error, "a container's #{kind}.cpu gives it a CPU limit, which EHOS sets none of"}

        true ->
          nil
      end
    end)
  end

  # What a container may be given or ask for is at most what its namespace allows, as Kubernetes
  # defaults it: its default and max within the quota's limits, its default request and min within
  # its requests. A quota's bare `cpu`, `memory` and `ephemeral-storage` bound requests as
  # `requests.cpu`, `requests.memory` and `requests.ephemeral-storage` do.
  @bounded_by [
    {"max", "limits"},
    {"default", "limits"},
    {"defaultRequest", "requests"},
    {"min", "requests"}
  ]

  defp above_quota(item, quota) do
    item = effective(item)

    Enum.find_value(
      for({kind, scope} <- @bounded_by, resource <- @resources, do: {kind, scope, resource}),
      fn {kind, scope, resource} ->
        Enum.find_value(keys(scope, resource), &above(item, quota, kind, &1, resource))
      end
    )
  end

  defp keys("requests", resource), do: ["requests.#{resource}", resource]
  defp keys("limits", resource), do: ["limits.#{resource}"]

  @doc """
  What `limits` give a container, as the API server takes each item of type `Container`
  (`SetDefaults_LimitRangeItem`): `defaultRequest`, `default`, `max` and `min`, each a resource to
  a quantity, a default not given being its max and a default request not given its default, or
  else its min. Where several items give one, as the API server applies them: a later item's
  default and default request over an earlier's, and the strictest bound, the least `max` and the
  greatest `min`, since every item's bounds are enforced.

      iex> Ehos.Cluster.Quota.container_defaults([%{"type" => "Container", "max" => %{"memory" => "2Gi"}}])
      %{"default" => %{"memory" => "2Gi"}, "defaultRequest" => %{"memory" => "2Gi"}, "max" => %{"memory" => "2Gi"}}
  """
  @spec container_defaults(limits()) :: %{String.t() => %{String.t() => String.t()}}
  def container_defaults(limits) when is_list(limits) do
    for %{"type" => "Container"} = item <- limits,
        item = effective(item),
        {kind, %{} = resources} <- item,
        kind in @kinds,
        reduce: %{} do
      defaults -> Map.update(defaults, kind, resources, &Map.merge(&1, resources, bound(kind)))
    end
  end

  # A later item's default over an earlier's; of two bounds, the stricter, and a readable one over
  # one that is not a quantity.
  defp bound("max"), do: fn _resource, a, b -> stricter(a, b, &Decimal.lt?/2) end
  defp bound("min"), do: fn _resource, a, b -> stricter(a, b, &Decimal.gt?/2) end
  defp bound(_default), do: fn _resource, _earlier, later -> later end

  defp stricter(a, b, stricter?) do
    case {amount(a), amount(b)} do
      {{:ok, x}, {:ok, y}} -> if stricter?.(y, x), do: b, else: a
      {nil, _b} -> b
      {_a, nil} -> a
    end
  end

  # A container item as the API server takes it (`SetDefaults_LimitRangeItem`): a default it does
  # not give is its max, and a default request it does not give is its default, or else its min.
  defp effective(item) do
    Enum.reduce(@resources, item, fn resource, item ->
      default = get_in(item, ["default", resource]) || get_in(item, ["max", resource])

      request =
        get_in(item, ["defaultRequest", resource]) || default || get_in(item, ["min", resource])

      item
      |> given("default", resource, default)
      |> given("defaultRequest", resource, request)
    end)
  end

  defp given(item, _kind, _resource, nil), do: item

  defp given(item, kind, resource, value),
    do: Map.update(item, kind, %{resource => value}, &Map.put(&1, resource, value))

  defp above(item, quota, kind, key, resource) do
    with %{^resource => asked} <- item[kind],
         %{^key => bound} <- quota,
         {:ok, asked} <- amount(asked),
         {:ok, most} <- amount(bound),
         true <- Decimal.gt?(asked, most) do
      {:error, "a container's #{kind}.#{resource} is more than the quota's #{key}, #{bound}"}
    else
      _within -> nil
    end
  end

  # As the API server holds a LimitRange: min ≤ defaultRequest ≤ default ≤ max, of each resource.
  @order ~w(min defaultRequest default max)

  defp item_inconsistent(item),
    do: Enum.find_value(@resources, &out_of_order(given_in_order(item, &1), &1))

  defp given_in_order(item, resource) do
    for kind <- @order,
        {:ok, amount} <- [amount(get_in(item, [kind, resource]))],
        do: {kind, amount}
  end

  defp out_of_order(given, resource) do
    given
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.find_value(fn [{lower, a}, {higher, b}] ->
      if Decimal.gt?(a, b),
        do: {:error, "a container's #{lower}.#{resource} is more than its #{higher}"}
    end)
  end

  # A quota on requests or limits refuses a container that names none, so the limits give each a
  # default, as Kubernetes defaults them: `requests.X` (or `X`) a default request, `limits.X` a
  # default.
  defp uncovered(limits, quota) do
    covered =
      for %{} = item <- limits,
          item = effective(item),
          {kind, keys} <- [
            {"defaultRequest", &keys("requests", &1)},
            {"default", &keys("limits", &1)}
          ],
          resource <- Map.keys(item[kind] || %{}),
          key <- keys.(resource),
          into: MapSet.new(),
          do: key

    bounded = for scope <- ~w(requests limits), r <- @resources, key <- keys(scope, r), do: key

    quota
    |> Map.keys()
    |> Enum.filter(&(&1 in bounded))
    |> Enum.sort()
    |> Enum.find_value(fn key ->
      if not MapSet.member?(covered, key),
        do:
          {:error,
           "give no default for #{key}, which the quota bounds, so a container naming none would be refused"}
    end)
  end

  @doc """
  An environment's own `quota` and `limits` over the installation's `base_quota` and `base_limits`,
  before they are held to `ceiling` (`applied/3`), as the operator applies them and the governance
  plane counts them, so both read one quota (D-98, D-143): the quota merged key by key over the
  base, then every key only the ceiling names given the ceiling's value, so no namespace drops a
  bound the chart sets; the limits given the base's for each resource they name nowhere
  (`filled_limits/2`). Nil is the installation's alone. A quota that is not a map is left for
  `check/2` to refuse.
  """
  @spec own(term(), term(), quota(), limits(), quota()) :: {term(), term()}
  def own(quota, limits, base_quota, base_limits, ceiling) do
    quota =
      case normalized(quota || %{}) do
        own when is_map(own) -> base_quota |> Map.merge(own) |> filled(ceiling)
        other -> other
      end

    limits = (limits || []) |> normalized_limits() |> filled_limits(base_limits)
    {quota, limits}
  end

  @doc """
  What a namespace is given for `quota` and `limits` under `ceiling`: the quota clamped to the
  ceiling (`clamped/2`), the limits without a CPU limit (`without_cpu_limit/1`) and held to that
  quota (`clamped_limits/2`), the sentences of what was held to the ceiling, and apart from them
  those of a CPU limit dropped, which is no matter of the ceiling. The operator applies it, and the governance plane counts a deployment against it, so the
  two read one quota (D-143).
  """
  @spec applied(quota(), term(), quota()) :: {quota(), term(), [String.t()], [String.t()]}
  def applied(quota, limits, ceiling) do
    {quota, held_quota} = clamped(quota, ceiling)
    {limits, dropped} = without_cpu_limit(limits)
    {limits, held_limits} = clamped_limits(limits, quota)
    {quota, limits, held_quota ++ held_limits, dropped}
  end

  @doc """
  `limits` without the CPU limit an item's `default` or `max` would give every container, which
  D-143 sets none of, and a sentence for each dropped (#1013's review): limits made before EHOS
  refused one, a template's among them, are applied all the same. The CPU request Kubernetes took
  from it is kept, written as the item's `defaultRequest.cpu` when it gave none, so a quota bounding
  `requests.cpu` still finds a default. Limits of another shape are left as they are.
  """
  @spec without_cpu_limit(term()) :: {term(), [String.t()]}
  def without_cpu_limit(limits), do: each_item(limits, &without_cpu_limit_item/2)

  # Each item of limits of the shape `check_limits/2` takes, bounded before anything is read, given
  # to `fun` with the sentences so far; limits of another shape are left as they are, with none.
  # One walk for every change the operator makes to limits, so none is made to limits another
  # leaves alone (#1021).
  defp each_item(limits, fun) when is_list(limits) and length(limits) <= @max_keys do
    if Enum.all?(limits, &(is_map(&1) and &1["type"] == "Container" and small?(&1))),
      do:
        limits
        |> Enum.map_reduce([], fun)
        |> then(fn {items, said} -> {items, Enum.reverse(said)} end),
      else: {limits, []}
  end

  defp each_item(limits, _fun), do: {limits, []}

  defp without_cpu_limit_item(item, dropped) do
    request = get_in(effective(item), ["defaultRequest", "cpu"])

    case for(kind <- @cpu_unlimited, is_map(item[kind]), is_map_key(item[kind], "cpu"), do: kind) do
      [] ->
        {item, dropped}

      kinds ->
        item =
          kinds
          |> Enum.reduce(item, fn kind, item ->
            Map.update!(item, kind, &Map.delete(&1, "cpu"))
          end)
          |> given("defaultRequest", "cpu", request)

        {item,
         Enum.reverse(
           for(
             kind <- kinds,
             do: "a container's #{kind}.cpu is not applied: EHOS sets no CPU limit"
           )
         ) ++ dropped}
    end
  end

  @doc """
  `quota` with each key `ceiling` bounds at the lower of the two, and a sentence for each key that
  was lowered (D-143, "Above the ceiling"): the operator cannot tell a ceiling lowered under a quota
  from a quota written too high, and applies the ceiling's value for both. A key the ceiling does
  not bound, or a value that is not a quantity, is left for `check/2` to keep or refuse.

      iex> Ehos.Cluster.Quota.clamped(%{"pods" => "30", "requests.cpu" => "1"}, %{"pods" => "20", "requests.cpu" => "2"})
      {%{"pods" => "20", "requests.cpu" => "1"}, ["pods 30 is held to the ceiling's 20"]}
  """
  @spec clamped(quota(), quota()) :: {quota(), [String.t()]}
  def clamped(quota, ceiling) when is_map(quota) and is_map(ceiling) do
    quota
    |> Enum.sort()
    |> Enum.map_reduce([], fn {key, value}, held ->
      with {:ok, most} <- amount(ceiling[key]),
           {:ok, asked} <- amount(value),
           true <- Decimal.gt?(asked, most) do
        {{key, ceiling[key]}, ["#{key} #{value} is held to the ceiling's #{ceiling[key]}" | held]}
      else
        _within -> {{key, value}, held}
      end
    end)
    |> then(fn {pairs, held} -> {Map.new(pairs), Enum.reverse(held)} end)
  end

  @doc """
  `limits` held to `quota`, as `check_limits/2` holds them, by lowering what is above it, with a
  sentence for each value lowered: what a container is given or may ask for at most the quota's
  bound, as Kubernetes defaults it, then `min` ≤ `defaultRequest` ≤ `default` ≤ `max` again by
  lowering the smaller kinds. What the operator
  applies once it has clamped a quota, so its namespace takes every pod the limits give. Limits of
  another shape are left as they are, for `check_limits/2` to refuse.
  """
  @spec clamped_limits(term(), quota()) :: {term(), [String.t()]}
  def clamped_limits(limits, quota), do: each_item(limits, &clamped_item(&1, quota, &2))

  defp clamped_item(item, quota, held) do
    Enum.reduce(@resources, {item, held}, &clamped_resource(&2, quota, &1))
  end

  # Each kind at most its bound in the quota, then at most the kind above it, from max down, on the
  # values Kubernetes would give; a value is written only where it changed.
  defp clamped_resource({item, held}, quota, resource) do
    effective = effective(item)

    {values, _above} =
      @order
      |> Enum.reverse()
      |> Enum.flat_map_reduce(nil, fn kind, above ->
        with value when is_binary(value) <- get_in(effective, [kind, resource]),
             {:ok, amount} <- amount(value) do
          bounds = [above | Enum.map(bounds_of(kind, resource), &bound_in(quota, &1))]

          lowest =
            Enum.min_by(
              [{amount, value} | Enum.reject(bounds, &is_nil/1)],
              &elem(&1, 0),
              Decimal
            )

          {[{kind, value, amount, lowest}], lowest}
        else
          _not_given -> {[], above}
        end
      end)

    Enum.reduce(values, {item, held}, fn {kind, value, amount, {lowest, text}}, {item, held} ->
      if Decimal.equal?(amount, lowest),
        do: {item, held},
        else:
          {given(item, kind, resource, text),
           ["a container's #{kind}.#{resource} #{value} is held to #{text}" | held]}
    end)
  end

  defp bounds_of(kind, resource) do
    scope = Enum.find_value(@bounded_by, fn {bounded, scope} -> bounded == kind && scope end)
    keys(scope, resource)
  end

  defp bound_in(quota, key) do
    with value when is_binary(value) <- quota[key],
         {:ok, amount} <- amount(value),
         do: {amount, value},
         else: (_none -> nil)
  end

  @doc """
  The ephemeral settings, from the chart's ceiling, quota and limits, held as the governance plane
  and the operator both hold them at start: the ceiling an object of quantities, the quota within
  it and filled with the keys it leaves out, the limits a container's within that quota.
  `{:error, sentence}` names the field that is not.
  """
  @spec settings(term(), term(), term()) ::
          {:ok, %{quota: quota(), limits: limits(), ceiling: quota()}} | {:error, String.t()}
  def settings(ceiling, quota, limits) do
    ceiling = normalized(ceiling)
    quota = normalized(quota)
    limits = normalized_limits(limits)

    with :ok <- held(check(ceiling, ceiling), "ceiling"),
         :ok <- held(check(quota, ceiling), "quota"),
         quota = filled(quota, ceiling),
         :ok <- held(check_limits(limits, quota), "limits") do
      {:ok, %{quota: quota, limits: limits, ceiling: ceiling}}
    end
  end

  defp held(:ok, _field), do: :ok
  defp held({:error, why}, field), do: {:error, "#{field}: #{why}"}
end

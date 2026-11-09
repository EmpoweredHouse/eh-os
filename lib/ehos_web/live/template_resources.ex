defmodule EhosWeb.TemplateResources do
  @moduledoc """
  Turns a template's quota and limits into what the console shows and back: each quota key with a
  label a person reads, in the order requests, limits, counts; and limits as fields, a container's
  `min`, `defaultRequest`, `default` and `max` of each resource, in place of a LimitRange's JSON.

  A template's limits replace the installation's resource by resource
  (`Ehos.Cluster.Quota.filled_limits/2`): a resource whose fields are all empty is the
  installation's, and an empty field of a resource the template gives is not set, which Kubernetes
  defaults. Limits of more than one item, which only the API gives, have no fields.
  """

  alias Ehos.Cluster.Quota

  @resource_labels %{"cpu" => "CPU", "memory" => "Memory", "ephemeral-storage" => "Scratch disk"}

  @kind_labels %{
    "min" => "Least",
    "defaultRequest" => "Default request",
    "default" => "Default limit",
    "max" => "Most"
  }

  # In the order the API server holds them, min ≤ defaultRequest ≤ default ≤ max; a kind
  # `Ehos.Cluster.Quota` takes that is not named here comes after them, by its own name.
  @order ~w(min defaultRequest default max)
  @kinds for kind <- @order ++ (Quota.kinds() -- @order),
             kind in Quota.kinds(),
             do: {kind, Map.get(@kind_labels, kind, kind)}

  @doc "A quota key as a person reads it: `requests.cpu` is \"CPU requested\"."
  @spec label(String.t()) :: String.t()
  def label("requests." <> resource), do: "#{resource_label(resource)} requested"
  def label("limits." <> resource), do: "#{resource_label(resource)} limit"
  def label("pods"), do: "Pods"
  def label(key) when is_map_key(@resource_labels, key), do: "#{@resource_labels[key]} requested"
  def label(key), do: key

  @doc "A resource a container's limits name, as a person reads it."
  @spec resource_label(String.t()) :: String.t()
  def resource_label(resource), do: Map.get(@resource_labels, resource, resource)

  @doc "`keys` in the order a person reads a quota: requests, then limits, then the rest."
  @spec quota_keys([String.t()]) :: [String.t()]
  def quota_keys(keys) do
    Enum.sort_by(keys, fn
      "requests." <> _resource = key -> {0, key}
      "limits." <> _resource = key -> {1, key}
      key -> {2, key}
    end)
  end

  @doc "The kinds a container's limits give, each with its label, in the order they are held."
  @spec kinds() :: [{String.t(), String.t()}]
  def kinds, do: @kinds

  @doc "The resources a container's limits name."
  @spec resources() :: [String.t()]
  defdelegate resources, to: Quota

  @doc """
  `limits` as fields, `%{resource => %{kind => quantity}}`, or `:items` when they are more than
  one item, or name a kind or resource the fields do not have, and so have none: a save from the
  fields would drop what they cannot show. nil, the installation's, has none filled.
  """
  @spec fields(Quota.limits() | nil) :: %{String.t() => %{String.t() => String.t()}} | :items
  def fields(nil), do: %{}
  def fields([]), do: %{}

  def fields([%{"type" => "Container"} = item]) do
    if shown_whole?(item) do
      for {kind, %{} = given} <- item, {resource, value} <- given, reduce: %{} do
        fields -> Map.update(fields, resource, %{kind => value}, &Map.put(&1, kind, value))
      end
    else
      :items
    end
  end

  def fields(_items), do: :items

  defp shown_whole?(item) do
    kinds = Enum.map(kinds(), &elem(&1, 0))

    Enum.all?(item, fn
      {"type", _container} -> true
      {kind, %{} = given} -> kind in kinds and Enum.all?(Map.keys(given), &(&1 in resources()))
      {_kind, _not_resources} -> false
    end)
  end

  @doc "The installation's limits as fields, its container items merged, for a person to compare."
  @spec installation_fields(Quota.limits()) :: %{String.t() => %{String.t() => String.t()}}
  def installation_fields(limits) do
    for %{"type" => "Container"} = item <- limits,
        {kind, _label} <- @kinds,
        %{} = given <- [item[kind]],
        {resource, value} <- given,
        resource in resources(),
        reduce: %{} do
      fields -> Map.update(fields, resource, %{kind => value}, &Map.put(&1, kind, value))
    end
  end

  @doc "Whether `fields` give `resource` anything, so it is the template's and not the installation's."
  @spec own?(map(), String.t()) :: boolean()
  def own?(fields, resource) when is_map(fields),
    do: Enum.any?(Map.get(fields, resource, %{}), fn {_kind, value} -> value not in [nil, ""] end)

  @doc """
  The fields a form sent as the limits the decision takes: one container item with each field
  given, or nil, the installation's, when none is. A resource or kind it does not know is left out;
  a value that is not text, which only a crafted request sends, is kept for the decision to refuse.
  Anything that is not fields is kept as it is, for the decision to refuse as the field it is.
  """
  @spec given(term()) :: term()
  def given(fields) when is_map(fields) do
    item =
      for resource <- resources(),
          {kind, _label} <- kinds(),
          value = fields |> at(resource) |> at(kind),
          value not in [nil, ""],
          reduce: %{} do
        item -> Map.update(item, kind, %{resource => value}, &Map.put(&1, resource, value))
      end

    if item == %{}, do: nil, else: [Map.put(item, "type", "Container")]
  end

  def given(other), do: other

  @doc """
  The limits' fields as a form sent them, for the form to show again before they are saved: only
  text is kept, and only the resources and kinds the form has, so a crafted event holds no more.
  """
  @spec typed(term()) :: %{String.t() => %{String.t() => String.t()}}
  def typed(limits) when is_map(limits) do
    for resource <- resources(), %{} = kinds <- [limits[resource]], into: %{} do
      {resource,
       for({kind, _label} <- kinds(), is_binary(kinds[kind]), into: %{}, do: {kind, kinds[kind]})}
    end
  end

  def typed(_other), do: %{}

  @doc """
  The quota's fields as a form sent them, for the form to show again before they are saved: only
  text is kept, and only the `keys` the form has.
  """
  @spec typed_quota(term(), [String.t()]) :: %{String.t() => String.t()}
  def typed_quota(quota, keys) when is_map(quota),
    do: for(key <- keys, is_binary(quota[key]), into: %{}, do: {key, quota[key]})

  def typed_quota(_other, _keys), do: %{}

  @doc """
  The quota fields a form sent as the decision takes them: each value trimmed, an empty one the
  installation's and so left out, and nil, the installation's whole, when none is left. Fields that
  are not text, which only a crafted request sends, are kept for the decision to refuse; anything
  that is not fields is kept as it is.
  """
  @spec quota_given(term()) :: term()
  def quota_given(quota) when is_map(quota) do
    given =
      for {key, value} <- quota,
          value = if(is_binary(value), do: String.trim(value), else: value),
          value not in [nil, ""],
          into: %{},
          do: {key, value}

    if given == %{}, do: nil, else: given
  end

  def quota_given(other), do: other

  defp at(map, key) when is_map(map) do
    case Map.get(map, key) do
      value when is_binary(value) -> String.trim(value)
      value -> value
    end
  end

  defp at(_other, _key), do: nil
end

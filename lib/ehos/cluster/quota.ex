defmodule Ehos.Cluster.Quota do
  @moduledoc """
  An ephemeral environment's quota and limits, held to the installation's ceiling (D-98).

  A quota is a `ResourceQuota`'s `hard`: a map of a resource's name to a Kubernetes quantity
  (`"500m"`, `"2"`, `"1Gi"`). The ceiling is the most any ephemeral environment may get, and its
  keys are the only keys a quota may name: a key it does not bound could be given anything. A
  template's quota is merged over the chart's ephemeral quota, key by key, and the result is held
  to the ceiling.

  Limits are a `LimitRange`'s `limits`, held to the shape the chart uses: items of type
  `Container`, with `defaultRequest`, `default`, `max` or `min`, each naming `cpu` or `memory`, each
  a quantity. A container's `max.memory` is at most the quota's `limits.memory`, so none may ask for
  more than its namespace allows.

  The governance plane refuses a template, and its own settings at start, with these; the operator
  refuses an `EhosEnvironment`'s spec with them again, as a second check.
  """

  alias Ehos.Cluster.Quantity

  @typedoc "A `ResourceQuota`'s `hard`: a resource's name to a quantity."
  @type quota :: %{String.t() => String.t()}

  @typedoc "A `LimitRange`'s `limits`."
  @type limits :: [map()]

  @kinds ~w(defaultRequest default max min)
  @resources ~w(cpu memory)

  # More keys than any quota or ceiling has reasons for, and a bound on what is checked.
  @max_keys 16

  @doc """
  `quota` with each value as a string, as a `ResourceQuota` writes it: a whole number from JSON or
  a values file, such as `pods: 6`, becomes `"6"`. Anything else is left for `check/2` to refuse.
  """
  @spec normalized(term()) :: term()
  def normalized(quota) when is_map(quota),
    do:
      Map.new(quota, fn {key, value} ->
        {key, if(is_integer(value), do: "#{value}", else: value)}
      end)

  def normalized(other), do: other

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
      if amount > most, do: {:error, "#{key} is more than the ceiling's #{ceiling[key]}"}
    end
  end

  # In thousandths of the quantity's unit, so cores, bytes and counts all compare.
  defp amount(value) when is_binary(value) do
    case Quantity.millicores(value) do
      {:ok, amount} when amount >= 0 -> {:ok, amount}
      _not_one -> nil
    end
  end

  defp amount(_value), do: nil

  @doc """
  `:ok` when `limits` are items of type `Container` with only `defaultRequest`, `default`, `max`
  and `min`, each naming only `cpu` and `memory`, each a quantity, and no container's `max.memory`
  is more than `quota`'s `limits.memory`; otherwise `{:error, sentence}`.
  """
  @spec check_limits(term(), quota()) :: :ok | {:error, String.t()}
  def check_limits(limits, quota) when is_list(limits) and length(limits) <= @max_keys do
    Enum.find_value(limits, :ok, &item_refused(&1, quota))
  end

  def check_limits(limits, _quota) when is_list(limits),
    do: {:error, "has more than #{@max_keys} items"}

  def check_limits(_limits, _quota), do: {:error, "is not a list"}

  defp item_refused(%{"type" => "Container"} = item, quota) do
    kinds = Map.delete(item, "type")

    Enum.find_value(Enum.sort(kinds), fn {kind, resources} ->
      cond do
        kind not in @kinds ->
          {:error, "a container's #{kind} is not one of #{Enum.join(@kinds, ", ")}"}

        not is_map(resources) ->
          {:error, "a container's #{kind} is not an object"}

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
          {:error, "a container's #{kind}.#{resource} is not cpu or memory"}

        amount(value) == nil ->
          {:error, "a container's #{kind}.#{resource} is not a quantity"}

        true ->
          nil
      end
    end)
  end

  defp above_quota(%{"max" => %{"memory" => max}}, %{"limits.memory" => bound}) do
    with {:ok, asked} <- amount(max),
         {:ok, most} <- amount(bound),
         true <- asked > most do
      {:error, "a container's max.memory is more than the quota's limits.memory, #{bound}"}
    else
      _within -> nil
    end
  end

  defp above_quota(_item, _quota), do: nil
end

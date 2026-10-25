defmodule Ehos.Applications.EhosYaml.V7 do
  @moduledoc false
  # D-51, D-143: `ehos.yaml/v7`, v6 and `needs.compute`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v7.json`, frozen once released. What it shares with v6 is read and
  # checked as v6 reads and checks it; the schema holds each value of `compute` to the form of a
  # quantity, and beside it each is checked to be more than nothing and a number Kubernetes holds.
  # A v6 file is converted to v7 by `from_v6/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Compute, Schema, V1, V6}
  alias Ehos.Cluster.Quantity

  @version "ehos.yaml/v7"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v7.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V6.words(), %{
           "#/properties/needs/properties/compute" => "must name cpu, memory or both",
           "#/properties/needs/properties/compute/properties/cpu" =>
             "must be CPU as a quantity of at most 20 characters: 250m for a quarter of a " <>
               "core, or 1 or 1.5 for whole cores",
           "#/properties/needs/properties/compute/properties/memory" =>
             "must be memory as a whole number of bytes with a suffix, of at most 20 " <>
               "characters: 512Mi or 1Gi"
         })

  @doc "The schema's file, byte for byte as the release carries it."
  @spec document() :: String.t()
  def document, do: @document

  @spec schema() :: map()
  def schema, do: @schema

  @spec read(term()) :: {:ok, EhosYaml.t()} | {:error, [Schema.error()]}
  def read(data) do
    with {:ok, valid} <- Schema.validate(data, @root, @schema, @words) do
      model = model(valid)

      case V6.beside_the_schema(valid, model) ++ more_than_nothing(model) do
        [] -> {:ok, model}
        errors -> {:error, errors}
      end
    end
  end

  @doc """
  A v6 document as v7 (D-51): the same keys with the same values, `schema` naming v7. v6 has no
  `needs.compute`, so the converted file asks for the environment's defaults, as the v6 file did
  (D-143).
  """
  @spec from_v6(map()) :: map()
  def from_v6(%{"schema" => "ehos.yaml/v6"} = document),
    do: Map.put(document, "schema", @version)

  defp model(valid) do
    model = V6.model(valid, @version)

    compute =
      case get_in(valid, ["needs", "compute"]) do
        nil -> nil
        compute -> %Compute{cpu: compute["cpu"], memory: compute["memory"]}
      end

    %{model | compute: compute}
  end

  # A request of nothing would leave the workload no room at all, and one past what Kubernetes
  # holds, a signed 64-bit number of its unit, is no request: both are refused.
  defp more_than_nothing(%EhosYaml{compute: nil}), do: []

  defp more_than_nothing(%EhosYaml{compute: %Compute{cpu: cpu, memory: memory}}) do
    check("cpu", cpu, &Quantity.millicores/1, "CPU") ++
      check("memory", memory, &Quantity.bytes/1, "memory")
  end

  defp check(_key, nil, _parse, _what), do: []

  defp check(key, value, parse, what) do
    case parse.(value) do
      {:ok, amount} when amount > 0 ->
        []

      {:ok, _nothing} ->
        [V1.error(["needs", "compute", key], "asks for no #{what} at all: name more than 0")]

      :error ->
        [V1.error(["needs", "compute", key], "is more #{what} than Kubernetes can hold")]
    end
  end
end

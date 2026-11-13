defmodule Ehos.Applications.EhosYaml.V7 do
  @moduledoc false
  # D-51, D-143: `ehos.yaml/v7`, v6 and `needs.compute`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v7.json`, frozen once released. What it shares with v6 is read and
  # checked as v6 reads and checks it; the schema holds each value of `compute` to the form of a
  # quantity, CPU of at most 999.999 cores, and beside it CPU is checked to be more than nothing
  # and memory to be at least the floor and a number Kubernetes holds.
  # A v6 file is converted to v7 by `from_v6/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Compute, Schema, V1, V6}
  alias Ehos.Cluster.Quantity
  alias Ehos.Cluster.V1Alpha1.EhosDeployment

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

  # A file meaning 512Mi that writes 512 is refused here, rather than its workload killed at every
  # start.
  @memory_floor EhosDeployment.memory_floor()

  @doc "The schema's file, byte for byte as the release carries it."
  @spec document() :: String.t()
  def document, do: @document

  @spec schema() :: map()
  def schema, do: @schema

  @spec read(term()) :: {:ok, EhosYaml.t()} | {:error, [Schema.error()]}
  def read(data) do
    with {:ok, valid} <- Schema.validate(data, @root, @schema, @words), do: checked(valid)
  end

  defp checked(valid) do
    model = model(valid, @version)

    case beside_the_schema(valid, model) do
      [] -> {:ok, model}
      errors -> {:error, errors}
    end
  end

  @doc false
  # What v8 says of the values it shares with v7.
  @spec words() :: map()
  def words, do: @words

  @doc false
  # The rules beside the schema v8 shares with v7.
  @spec beside_the_schema(map(), EhosYaml.t()) :: [Schema.error()]
  def beside_the_schema(valid, model),
    do: V6.beside_the_schema(valid, model) ++ more_than_nothing(model)

  @doc """
  A v6 document as v7 (D-51): the same keys with the same values, `schema` naming v7. v6 has no
  `needs.compute`, so the converted file asks for the environment's defaults, as the v6 file did
  (D-143).
  """
  @spec from_v6(map()) :: map()
  def from_v6(%{"schema" => "ehos.yaml/v6"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # v7's model, under `version`: v8 reads what it shares with v7 as v7 does.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V6.model(valid, version)

    compute =
      case get_in(valid, ["needs", "compute"]) do
        nil -> nil
        compute -> %Compute{cpu: compute["cpu"], memory: compute["memory"]}
      end

    %{model | compute: compute}
  end

  # A request of no CPU would leave the workload no room at all; memory below the floor cannot
  # start a container, and memory past what Kubernetes holds, a signed 64-bit number of bytes, is
  # no request. The schema bounds CPU below what Kubernetes holds.
  defp more_than_nothing(%EhosYaml{compute: nil}), do: []

  defp more_than_nothing(%EhosYaml{compute: %Compute{cpu: cpu, memory: memory}}) do
    cpu(cpu) ++ memory(memory)
  end

  defp cpu(nil), do: []

  defp cpu(cpu) do
    case Quantity.millicores(cpu) do
      {:ok, millicores} when millicores > 0 ->
        []

      _nothing ->
        [V1.error(["needs", "compute", "cpu"], "asks for no CPU at all: name more than 0")]
    end
  end

  defp memory(nil), do: []

  defp memory(memory) do
    case Quantity.bytes(memory) do
      {:ok, bytes} when bytes >= @memory_floor ->
        []

      {:ok, _less} ->
        [
          V1.error(
            ["needs", "compute", "memory"],
            "is less than 16Mi, too little to start a container"
          )
        ]

      :error ->
        [V1.error(["needs", "compute", "memory"], "is more memory than Kubernetes can hold")]
    end
  end
end

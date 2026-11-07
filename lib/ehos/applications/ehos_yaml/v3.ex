defmodule Ehos.Applications.EhosYaml.V3 do
  @moduledoc false
  # D-51, D-81: `ehos.yaml/v3`, v2 and `needs.people`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v3.json`, frozen once released. What it shares with v2 is read and
  # checked as v2 reads and checks it; `needs.people` has one value, `read`, which the schema
  # holds it to. A v2 file is converted to v3 by `from_v2/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, V2}

  @version "ehos.yaml/v3"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v3.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V2.words(), %{
           "#/properties/needs/properties/people" =>
             "must be read, the one way to need the people"
         })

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
    model = model(valid)

    case V2.beside_the_schema(valid, model) do
      [] -> {:ok, model}
      errors -> {:error, errors}
    end
  end

  @doc """
  A v2 document as v3 (D-51): the same keys with the same values, `schema` naming v3. v2 has no
  `needs.people`, so the converted file reads nobody, as the v2 file did not (D-81).
  """
  @spec from_v2(map()) :: map()
  def from_v2(%{"schema" => "ehos.yaml/v2"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # What v4 says of the values it shares with v3.
  @spec words() :: map()
  def words, do: @words

  defp model(valid), do: model(valid, @version)

  @doc false
  # v3's model, under `version`: v4 reads what it shares with v3 as v3 does.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V2.model(valid, version)

    case get_in(valid, ["needs", "people"]) do
      "read" -> %{model | people: :read}
      nil -> model
    end
  end
end

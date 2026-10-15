defmodule Ehos.Applications.EhosYaml.V4 do
  @moduledoc false
  # D-51, D-98: `ehos.yaml/v4`, v3 and `needs.database.seed`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v4.json`, frozen once released. What it shares with v3 is read and
  # checked as v3 reads and checks it; the seed is a command, held by the schema to the shape of
  # `migrate`. A v3 file is converted to v4 by `from_v3/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, V2, V3}

  @version "ehos.yaml/v4"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v4.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @doc "The schema's file, byte for byte as the release carries it."
  @spec document() :: String.t()
  def document, do: @document

  @spec schema() :: map()
  def schema, do: @schema

  @spec read(term()) :: {:ok, EhosYaml.t()} | {:error, [Schema.error()]}
  def read(data) do
    with {:ok, valid} <- Schema.validate(data, @root, @schema, V3.words()) do
      model = model(valid)

      case V2.beside_the_schema(valid, model) do
        [] -> {:ok, model}
        errors -> {:error, errors}
      end
    end
  end

  @doc """
  A v3 document as v4 (D-51): the same keys with the same values, `schema` naming v4. v3 has no
  `needs.database.seed`, so the converted file seeds nothing, as the v3 file did not (D-98).
  """
  @spec from_v3(map()) :: map()
  def from_v3(%{"schema" => "ehos.yaml/v3"} = document),
    do: Map.put(document, "schema", @version)

  defp model(valid) do
    model = V3.model(valid, @version)

    case get_in(valid, ["needs", "database", "seed"]) do
      [_ | _] = seed -> %{model | database: %{model.database | seed: seed}}
      nil -> model
    end
  end
end

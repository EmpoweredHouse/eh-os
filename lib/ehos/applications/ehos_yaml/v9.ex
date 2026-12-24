defmodule Ehos.Applications.EhosYaml.V9 do
  @moduledoc false
  # D-51, D-259: `ehos.yaml/v9`, v8 with `needs.people` a mapping: whose people the workload lists,
  # and whether it asks what they may do in it. Its JSON Schema is `priv/schemas/ehos.yaml/v9.json`,
  # frozen once released. What it shares with v8 is read and checked as v8 reads and checks it.
  # A v8 file is converted to v9 by `from_v8/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{People, Schema, V8}

  @version "ehos.yaml/v9"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v9.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V8.words(), %{
           "#/properties/needs/properties/people" =>
             "is required: whose people the workload lists, company or application",
           "#/properties/needs/properties/people/properties/list" =>
             "must be company, for everyone in the company, or application, for only the " <>
               "people with a role in this application",
           "#/properties/needs/properties/people/properties/capabilities" =>
             "must be check, the one way to ask what people may do"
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

    case V8.beside_the_schema(valid, model) do
      [] -> {:ok, model}
      errors -> {:error, errors}
    end
  end

  @doc """
  A v8 document as v9 (D-51): the same keys with the same values, `schema` naming v9, but for
  `needs.people`. v8's `read` is everyone in the company and asks for no check, which v9 writes
  `list: company` (D-259).
  """
  @spec from_v8(map()) :: map()
  def from_v8(%{"schema" => "ehos.yaml/v8"} = document),
    do: document |> Map.put("schema", @version) |> people_as_a_mapping()

  defp people_as_a_mapping(%{"needs" => %{"people" => "read"}} = document),
    do: put_in(document, ["needs", "people"], %{"list" => "company"})

  defp people_as_a_mapping(document), do: document

  # v8 reads `needs.people` as its one value, so it is given the document without the mapping.
  defp model(valid) do
    {people, shared} = pop_in(valid, ["needs", "people"])
    %{V8.model(shared, @version) | people: people(people)}
  end

  defp people(nil), do: nil

  defp people(%{"list" => list} = people),
    do: %People{list: list(list), capabilities: capabilities(people["capabilities"])}

  defp list("company"), do: :company
  defp list("application"), do: :application

  defp capabilities("check"), do: :check
  defp capabilities(nil), do: nil
end

defmodule Ehos.Applications.EhosYaml.V2 do
  @moduledoc false
  # D-51, D-69: `ehos.yaml/v2`, v1 and `sign_in`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v2.json`, frozen once released. What it shares with v1 is read as v1
  # reads it; beside the schema it also checks that `sign_in` has a public entry `web`, where
  # sign-in returns (D-68), and that its applications are not the one the file names. A v1 file is
  # converted to v2 by `from_v1/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, SignIn, V1}

  @version "ehos.yaml/v2"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v2.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V1.words(), %{
           "#/$defs/application" =>
             "must be lowercase letters, digits and dashes, starting with a letter and not " <>
               "ending with a dash, 63 characters at most",
           "#/$defs/application/not" => "is the platform's own namespace",
           "#/properties/sign_in/properties/applications" =>
             "must name each application once, at most 16 of them"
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
    model = model(valid, @version)

    case beside_the_schema(valid, model) do
      [] -> {:ok, model}
      errors -> {:error, errors}
    end
  end

  @doc """
  A v1 document as v2 (D-51): the same keys with the same values, `schema` naming v2. v1 has no
  `sign_in`, so the converted file signs nobody in, as the v1 file did not (D-69).
  """
  @spec from_v1(map()) :: map()
  def from_v1(%{"schema" => "ehos.yaml/v1"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # What v2 checks beside its schema, which later versions share: v1's, and sign_in's.
  @spec beside_the_schema(map(), EhosYaml.t()) :: [Schema.error()]
  def beside_the_schema(valid, model), do: shared(valid) ++ sign_in(model)

  @doc false
  @spec words() :: map()
  def words, do: @words

  # What v1 checks beside its schema, which v2 shares.
  defp shared(valid) do
    case V1.beside_the_schema(valid) do
      :ok -> []
      {:error, errors} -> errors
    end
  end

  # D-68: sign-in returns to the host of the entry web, so it must be public; and the list names
  # the others, never the application the file names (D-66, D-69). Read from the model, so the
  # entry's public is the one EHOS applies.
  defp sign_in(%EhosYaml{sign_in: nil}), do: []
  defp sign_in(%EhosYaml{} = model), do: public_web(model) ++ not_its_own(model)

  defp public_web(model) do
    if Enum.any?(model.serves, &(&1.name == "web" and &1.public)),
      do: [],
      else: [
        V1.error(
          ["sign_in"],
          "needs an entry of serves named web with public: true, where sign-in returns"
        )
      ]
  end

  defp not_its_own(model) do
    for {name, index} <- Enum.with_index(model.sign_in.applications),
        name == model.application,
        do: V1.error(["sign_in", "applications", index], "is the application this file names")
  end

  @doc false
  # v1's model with v2's sign_in, under `version`, which later versions share.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V1.model(valid, version)

    case Map.fetch(valid, "sign_in") do
      {:ok, sign_in} ->
        %{model | sign_in: %SignIn{applications: Map.get(sign_in, "applications", [])}}

      :error ->
        model
    end
  end
end

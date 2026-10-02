defmodule Ehos.Applications.EhosYaml.V2 do
  @moduledoc false
  # D-51, D-69: `ehos.yaml/v2`, v1 and `sign_in`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v2.json`, frozen once released. What it shares with v1 is read as v1
  # reads it; beside the schema it also checks that `sign_in` has a public entry `web`, where
  # sign-in returns (D-68). A v1 file is converted to v2 by `from_v1/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, SignIn, V1}

  @version "ehos.yaml/v2"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v2.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @public_default get_in(@schema, ["$defs", "serve", "properties", "public", "default"])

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
    with {:ok, valid} <- Schema.validate(data, @root, @schema, @words),
         :ok <- beside_the_schema(valid) do
      {:ok, model(valid)}
    end
  end

  @doc """
  A v1 document as v2 (D-51): the same keys with the same values, `schema` naming v2. v1 has no
  `sign_in`, so the converted file signs nobody in, as the v1 file did not (D-69).
  """
  @spec from_v1(map()) :: map()
  def from_v1(%{"schema" => "ehos.yaml/v1"} = document),
    do: Map.put(document, "schema", @version)

  defp beside_the_schema(valid) do
    shared =
      case V1.beside_the_schema(valid) do
        :ok -> []
        {:error, errors} -> errors
      end

    errors = shared ++ sign_in_needs_web(valid)
    if errors == [], do: :ok, else: {:error, errors}
  end

  # D-68: sign-in returns to the host of the entry web, so it must be public.
  defp sign_in_needs_web(%{"sign_in" => _sign_in} = valid) do
    public_web? =
      valid
      |> Map.get("serves", [])
      |> Enum.any?(&(&1["name"] == "web" and Map.get(&1, "public", @public_default) == true))

    if public_web?,
      do: [],
      else: [
        V1.error(
          ["sign_in"],
          "needs an entry of serves named web with public: true, where sign-in returns"
        )
      ]
  end

  defp sign_in_needs_web(_valid), do: []

  defp model(valid) do
    model = V1.model(valid, @version)

    case Map.fetch(valid, "sign_in") do
      {:ok, sign_in} ->
        %{model | sign_in: %SignIn{applications: Map.get(sign_in, "applications", [])}}

      :error ->
        model
    end
  end
end

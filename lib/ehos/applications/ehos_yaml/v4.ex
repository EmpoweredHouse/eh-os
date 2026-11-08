defmodule Ehos.Applications.EhosYaml.V4 do
  @moduledoc false
  # D-51, D-98, D-99: `ehos.yaml/v4`, v3, `needs.database.seed` and `needs.secrets`. Its JSON
  # Schema is `priv/schemas/ehos.yaml/v4.json`, frozen once released. What it shares with v3 is
  # read and checked as v3 reads and checks it; the seed is a command, held by the schema to the
  # shape of `migrate`; a secret's name is held by the schema to `Ehos.Secrets.Secret`'s rule, and
  # each name once is checked beside it. A v3 file is converted to v4 by `from_v3/1`, which changes
  # no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, Secret, V1, V2, V3}

  @version "ehos.yaml/v4"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v4.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V3.words(), %{
           "#/$defs/secret/properties/name" =>
             "must be a lowercase word of at most 63 letters, digits and underscores, " <>
               "starting with a letter",
           "#/$defs/secret/properties/name/not" =>
             "is a name EHOS gives every workload or the runtime reads or sets in every " <>
               "container (ehos_*, database_*, phx_*, otel_*, pg*, release_*, erl_*, elixir_*, " <>
               "ld_*, lc_*, kubernetes_*, secret_key_base, path, home, hostname, lang, shell, " <>
               "user, tmpdir)",
           "#/$defs/secret/properties/version" =>
             "must be a version, an integer from 1 to 2147483647",
           "#/properties/needs/properties/secrets" => "must list at most 32 secrets"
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

  @doc false
  # What v5 says of the values it shares with v4.
  @spec words() :: map()
  def words, do: @words

  @doc false
  # The rules beside the schema v5 shares with v4.
  @spec beside_the_schema(map(), EhosYaml.t()) :: [Schema.error()]
  def beside_the_schema(valid, model),
    do: V2.beside_the_schema(valid, model) ++ each_secret_once(valid)

  @doc """
  A v3 document as v4 (D-51): the same keys with the same values, `schema` naming v4. v3 has no
  `needs.database.seed` and no `needs.secrets`, so the converted file seeds nothing and is given
  no secret, as the v3 file was not (D-98, D-99).
  """
  @spec from_v3(map()) :: map()
  def from_v3(%{"schema" => "ehos.yaml/v3"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # v4's model, under `version`: v5 reads what it shares with v4 as v4 does.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V3.model(valid, version)

    model =
      case get_in(valid, ["needs", "database", "seed"]) do
        [_ | _] = seed -> %{model | database: %{model.database | seed: seed}}
        nil -> model
      end

    secrets =
      for secret <- get_in(valid, ["needs", "secrets"]) || [],
          do: %Secret{name: secret["name"], version: secret["version"]}

    %{model | secrets: secrets}
  end

  # D-99: a name is one variable, so the workload is given it once.
  defp each_secret_once(valid) do
    secrets = valid |> get_in(["needs", "secrets"]) |> List.wrap() |> Enum.with_index()

    {errors, _first} =
      Enum.reduce(secrets, {[], %{}}, fn {%{"name" => name}, index}, {errors, first} ->
        case first do
          %{^name => earlier} ->
            error =
              V1.error(
                ["needs", "secrets", index, "name"],
                "is also the name of needs.secrets[#{earlier}]"
              )

            {[error | errors], first}

          _new ->
            {errors, Map.put(first, name, index)}
        end
      end)

    Enum.reverse(errors)
  end
end

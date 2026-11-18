defmodule Ehos.Applications.EhosYaml.V1 do
  @moduledoc false
  # D-51: `ehos.yaml/v1`. Its JSON Schema is `priv/schemas/ehos.yaml/v1.json`, frozen once released,
  # and this module is its parser into the one internal model. The rules the schema cannot say are
  # checked here, after it: serve names and ports are unique, and the health port is not served.
  # Defaults are applied here and nowhere else, and they are the schema's own.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Database, Health, Schema, Serve}

  @version "ehos.yaml/v1"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v1.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @public_default get_in(@schema, ["$defs", "serve", "properties", "public", "default"])

  # Where a reason in the schema's own terms would quote a pattern or give half a range.
  @words %{
    "#/$defs/port" => "must be an integer from 1024 to 65535",
    "#/$defs/path" =>
      "must be an HTTP path: a slash, then printable ASCII without spaces, 256 characters at most",
    "#/$defs/serve/properties/name" =>
      "must be at most 15 lowercase letters, digits and single dashes, starting with a letter " <>
        "and not ending with a dash",
    "#/properties/application" =>
      "must be lowercase letters, digits and dashes, starting with a letter and not ending with " <>
        "a dash, 63 characters at most",
    "#/properties/application/not" => "is the platform's own namespace",
    "#/properties/needs/properties/database/properties/version" =>
      "must be a PostgreSQL major version, such as 16, or a lowest one, such as \">= 16\""
  }

  @doc "The schema's file, byte for byte as the release carries it."
  @spec document() :: String.t()
  def document, do: @document

  @spec schema() :: map()
  def schema, do: @schema

  @spec read(term()) :: {:ok, EhosYaml.t()} | {:error, [Schema.error()]}
  def read(data) do
    with {:ok, valid} <- Schema.validate(data, @root, @schema, @words),
         :ok <- beside_the_schema(valid) do
      {:ok, model(valid, @version)}
    end
  end

  @doc false
  # The reasons and the model every later version shares with this one, which reads them the same.
  @spec words() :: map()
  def words, do: @words

  @doc false
  @spec beside_the_schema(map()) :: :ok | {:error, [Schema.error()]}
  def beside_the_schema(valid) do
    serves = Map.get(valid, "serves", [])
    health_port = get_in(valid, ["health", "port"])

    errors =
      repeated(serves, "name", &"is also the name of serves[#{&1}]") ++
        repeated(serves, "port", &"is also the port of serves[#{&1}]") ++
        for {%{"port" => ^health_port}, index} <- Enum.with_index(serves),
            do:
              error(
                ["health", "port"],
                "is also the port of serves[#{index}]; it is never served"
              )

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp repeated(serves, key, message),
    do:
      each_once(
        serves,
        &Map.fetch!(&1, key),
        fn _serve, index, earlier -> error(["serves", index, key], message.(earlier)) end
      )

  @doc false
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    health = Map.fetch!(valid, "health")

    %EhosYaml{
      version: version,
      application: Map.get(valid, "application"),
      database: database(get_in(valid, ["needs", "database"])),
      serves:
        for serve <- Map.get(valid, "serves", []) do
          %Serve{
            name: serve["name"],
            port: serve["port"],
            public: Map.get(serve, "public", @public_default)
          }
        end,
      health: %Health{port: health["port"], ready: health["ready"], live: health["live"]}
    }
  end

  defp database(nil), do: nil

  defp database(database) do
    %Database{
      engine: database["engine"],
      version: Map.get(database, "version"),
      migrate: Map.get(database, "migrate", [])
    }
  end

  @doc false
  @spec error(list(), String.t()) :: Schema.error()
  def error(path, message), do: %{path: path, line: nil, message: message}

  @doc false
  # Each entry of a list that the file names once, by `key`: `repeated` gives the error of a
  # repeated entry, from the entry, its index and the index of the first entry with the same key.
  # In the entries' order.
  @spec each_once(
          [term()],
          (term() -> term()),
          (term(), non_neg_integer(), non_neg_integer() -> Schema.error())
        ) :: [Schema.error()]
  def each_once(entries, key, repeated) do
    {errors, _first} =
      entries
      |> Enum.with_index()
      |> Enum.reduce({[], %{}}, fn {entry, index}, {errors, first} ->
        value = key.(entry)

        case first do
          %{^value => earlier} -> {[repeated.(entry, index, earlier) | errors], first}
          _new -> {errors, Map.put(first, value, index)}
        end
      end)

    Enum.reverse(errors)
  end
end

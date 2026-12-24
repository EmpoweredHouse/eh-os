defmodule Ehos.Applications.EhosYaml.V8 do
  @moduledoc false
  # D-51, D-175: `ehos.yaml/v8`, v7 with `kind` and `needs.services`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v8.json`, frozen once released. What it shares with v7 is read and
  # checked as v7 reads and checks it. The schema itself holds a utility service to what it may
  # give, in its `if` and `then`, so an editor refuses the same files; this module says each of
  # those refusals in words a person can act on. Beside the schema are checked each service once,
  # and never the application the file names.
  # A v7 file is converted to v8 by `from_v7/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Schema, Service, V1, V7}

  @version "ehos.yaml/v8"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v8.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  # What a utility service may not give, each with why and what to do, at the place the schema's
  # `then` refuses it.
  @not_for_a_service %{
    "#/then" =>
      "is required for a utility service, which has no contract to take its name from: " <>
        "name the service here",
    "#/then/properties/needs/properties/database" =>
      "is not for a utility service, which keeps no data of its own: remove it",
    "#/then/properties/needs/properties/people" =>
      "is not for a utility service, which does not read the people directory: remove it",
    "#/then/properties/needs/properties/mail" =>
      "is not for a utility service, which sends no mail through EHOS: remove it",
    "#/then/properties/needs/properties/services" =>
      "is not for a utility service, which calls no other utility service: remove it",
    "#/then/properties/sign_in" =>
      "is not for a utility service, which signs nobody in: remove it",
    "#/then/properties/serves/items/properties/public/not" =>
      "must not be true for a utility service: only the applications of its environment " <>
        "reach it, each with a service agreement"
  }

  @words V7.words()
         |> Map.merge(@not_for_a_service)
         |> Map.merge(%{
           "#/properties/kind" =>
             "must be application, a workload with a contract, or service, a utility service",
           "#/properties/needs/properties/services" => "must list at most 16 utility services"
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
  # What v9 says of the values it shares with v8.
  @spec words() :: map()
  def words, do: @words

  @doc false
  # The rules beside the schema v9 shares with v8.
  @spec beside_the_schema(map(), EhosYaml.t()) :: [Schema.error()]
  def beside_the_schema(valid, model),
    do: V7.beside_the_schema(valid, model) ++ each_service_once(model) ++ not_its_own(model)

  @doc """
  A v7 document as v8 (D-51): the same keys with the same values, `schema` naming v8. v7 has no
  `kind` and no `needs.services`, so the converted file is an application's and asks for no
  utility service, as the v7 file was and did not (D-175).
  """
  @spec from_v7(map()) :: map()
  def from_v7(%{"schema" => "ehos.yaml/v7"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # v8's model, under `version`: v9 reads what it shares with v8 as v8 does.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V7.model(valid, version)

    services =
      for service <- get_in(valid, ["needs", "services"]) || [],
          do: %Service{name: service["name"]}

    %{model | kind: kind(Map.get(valid, "kind", "application")), services: services}
  end

  defp kind("application"), do: :application
  defp kind("service"), do: :service

  # D-175: a service agreement is for one application and one service, so the file names each
  # service once.
  defp each_service_once(%EhosYaml{services: services}),
    do:
      V1.each_once(
        services,
        fn %Service{name: name} -> name end,
        fn _service, index, earlier ->
          V1.error(
            ["needs", "services", index, "name"],
            "is also the name of needs.services[#{earlier}]"
          )
        end
      )

  # A name is one workload: the application the file names is not a utility service it calls.
  defp not_its_own(%EhosYaml{application: application, services: services}) do
    for {%Service{name: ^application}, index} <- Enum.with_index(services),
        do:
          V1.error(
            ["needs", "services", index, "name"],
            "is the application this file names, and an application is not a utility service"
          )
  end
end

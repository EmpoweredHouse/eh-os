defmodule Ehos.Applications.EhosYaml.V6 do
  @moduledoc false
  # D-51, D-140: `ehos.yaml/v6`, v5 and `needs.mail`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v6.json`, frozen once released. What it shares with v5 is read and
  # checked as v5 reads and checks it; a reply domain is held by the schema to the pattern of v5's
  # hosts, so an address or a pattern is refused; beside it are checked a name no mail from
  # outside reaches, and each domain once.
  # A v5 file is converted to v6 by `from_v5/1`, which changes no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Mail, Schema, V1, V5}

  @version "ehos.yaml/v6"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v6.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V5.words(), %{
           "#/$defs/reply_domain" =>
             "must be a domain's DNS name in lowercase, such as reply.office.example.org, of at " <>
               "most 253 characters: never an address, and never a pattern",
           "#/properties/needs/properties/mail/properties/level" =>
             "must be internal, to people in EHOS's directory only, or external, to any " <>
               "address as well",
           "#/properties/needs/properties/mail/properties/reply_domains" =>
             "must list at most 8 domains"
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
  # What v7 says of the values it shares with v6.
  @spec words() :: map()
  def words, do: @words

  @doc false
  # The rules beside the schema v7 shares with v6.
  @spec beside_the_schema(map(), EhosYaml.t()) :: [Schema.error()]
  def beside_the_schema(valid, model),
    do: V5.beside_the_schema(valid, model) ++ reachable(model) ++ each_domain_once(model)

  @doc """
  A v5 document as v6 (D-51): the same keys with the same values, `schema` naming v6. v5 has no
  `needs.mail`, so the converted file sends no mail, as the v5 file did not (D-140).
  """
  @spec from_v5(map()) :: map()
  def from_v5(%{"schema" => "ehos.yaml/v5"} = document),
    do: Map.put(document, "schema", @version)

  @doc false
  # v6's model, under `version`: v7 reads what it shares with v6 as v6 does.
  @spec model(map(), String.t()) :: EhosYaml.t()
  def model(valid, version) do
    model = V5.model(valid, version)

    mail =
      case get_in(valid, ["needs", "mail"]) do
        nil ->
          nil

        mail ->
          %Mail{
            level: level(mail["level"]),
            reply_domains: Map.get(mail, "reply_domains", [])
          }
      end

    %{model | mail: mail}
  end

  defp level("internal"), do: :internal
  defp level("external"), do: :external

  # A domain no mail from outside the installation reaches is refused: replies would never arrive.
  defp reachable(%EhosYaml{mail: nil}), do: []

  defp reachable(%EhosYaml{mail: %Mail{reply_domains: domains}}) do
    for {domain, index} <- Enum.with_index(domains),
        top = V5.inside_name(domain),
        top != nil,
        do:
          V1.error(
            ["needs", "mail", "reply_domains", index],
            "is a name under #{top}, which only a network inside answers, or none: no mail " <>
              "from outside reaches it"
          )
  end

  # D-140: an agreement covers each domain it names, so the file names each once.
  defp each_domain_once(%EhosYaml{mail: nil}), do: []

  defp each_domain_once(%EhosYaml{mail: %Mail{reply_domains: domains}}) do
    {errors, _first} =
      domains
      |> Enum.with_index()
      |> Enum.reduce({[], %{}}, fn {domain, index}, {errors, first} ->
        case first do
          %{^domain => earlier} ->
            error =
              V1.error(
                ["needs", "mail", "reply_domains", index],
                "is also needs.mail.reply_domains[#{earlier}]"
              )

            {[error | errors], first}

          _new ->
            {errors, Map.put(first, domain, index)}
        end
      end)

    Enum.reverse(errors)
  end
end

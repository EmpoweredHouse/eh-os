defmodule Ehos.Applications.EhosYaml.V5 do
  @moduledoc false
  # D-51, D-135: `ehos.yaml/v5`, v4 and `needs.egress`. Its JSON Schema is
  # `priv/schemas/ehos.yaml/v5.json`, frozen once released. What it shares with v4 is read and
  # checked as v4 reads and checks it; a host is held by the schema to the pattern the chart holds
  # the governance plane's proxy's hosts to, so an address or a pattern is refused, and each host
  # and port once is checked beside it. A v4 file is converted to v5 by `from_v4/1`, which changes
  # no meaning.

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Egress, Schema, V1, V4}

  @version "ehos.yaml/v5"
  @file_path Path.expand("../../../../priv/schemas/ehos.yaml/v5.json", __DIR__)
  @external_resource @file_path
  @document File.read!(@file_path)
  @schema Jason.decode!(@document)
  @root Schema.build!(@schema)

  @words Map.merge(V4.words(), %{
           "#/$defs/egress/properties/host" =>
             "must be a host's DNS name in lowercase, such as registry.example.org, of at most " <>
               "253 characters: never an address, and never a pattern",
           "#/$defs/egress/properties/host/not" =>
             "is a name inside a network, under local, localhost, internal, svc, arpa or " <>
               "invalid, never a host outside the installation",
           "#/$defs/egress/properties/port" => "must be a port, an integer from 1 to 65535",
           "#/properties/needs/properties/egress" => "must list at most 32 hosts"
         })

  @doc "The schema's file, byte for byte as the release carries it."
  @spec document() :: String.t()
  def document, do: @document

  @spec schema() :: map()
  def schema, do: @schema

  @spec read(term()) :: {:ok, EhosYaml.t()} | {:error, [Schema.error()]}
  def read(data) do
    with {:ok, valid} <- Schema.validate(data, @root, @schema, @words) do
      model = model(valid)

      case V4.beside_the_schema(valid, model) ++ no_line_break(model) ++ each_host_once(model) do
        [] -> {:ok, model}
        errors -> {:error, errors}
      end
    end
  end

  @doc """
  A v4 document as v5 (D-51): the same keys with the same values, `schema` naming v5. v4 has no
  `needs.egress`, so the converted file reaches no host outside the installation, as the v4 file
  did not (D-135).
  """
  @spec from_v4(map()) :: map()
  def from_v4(%{"schema" => "ehos.yaml/v4"} = document),
    do: Map.put(document, "schema", @version)

  defp model(valid) do
    model = V4.model(valid, @version)

    egress =
      for entry <- get_in(valid, ["needs", "egress"]) || [],
          do: %Egress{host: entry["host"], port: Map.get(entry, "port", Egress.default_port())}

    %{model | egress: egress}
  end

  # The schema's `$` ends the text in JSON Schema's regular expressions, but JSV compiles it with
  # PCRE, where it also matches before a final line break: `registry.example.org\n` passes it. A
  # host is one line, so one that holds a break is refused as the schema means to.
  defp no_line_break(model) do
    for {%Egress{host: host}, index} <- Enum.with_index(model.egress),
        String.contains?(host, "\n"),
        do: V1.error(["needs", "egress", index, "host"], @words["#/$defs/egress/properties/host"])
  end

  # D-135: the proxy admits a host on a port once, so the file names it once; a port left out is
  # 443, so `{host: a}` and `{host: a, port: 443}` are the same.
  defp each_host_once(model) do
    {errors, _first} =
      model.egress
      |> Enum.with_index()
      |> Enum.reduce({[], %{}}, fn {%Egress{host: host, port: port}, index}, {errors, first} ->
        case first do
          %{{^host, ^port} => earlier} ->
            error =
              V1.error(
                ["needs", "egress", index],
                "names #{host} on port #{port}, as needs.egress[#{earlier}] does"
              )

            {[error | errors], first}

          _new ->
            {errors, Map.put(first, {host, port}, index)}
        end
      end)

    Enum.reverse(errors)
  end
end

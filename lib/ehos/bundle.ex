defmodule Ehos.Bundle do
  @moduledoc """
  A bundle's index, `bundle.json` (D-146): the files a deployment of one image takes, written
  together by `mix ehos_contract.bundle` beside that image, each named by its path, its size and
  its SHA-256. `docs/bundle.md` says what a bundle is and who reads it.

  EHOS owns the format. Each version is a JSON Schema in `priv/schemas/ehos.bundle/`, frozen once
  released and copied unchanged into ehos_contract, which checks what it writes against it.
  Beside the schema, `validate/1` keeps the two rules a schema cannot state: the graph documents
  hold at most `Ehos.Landscape.max_total_bytes/0` in all, and no path is named twice.

  `ehos.bundle/v2` adds `openapi`, a utility service's description of its API, one file at the
  bundle's root (D-175). The index cannot say whose bundle it is; whoever reads the manifest
  refuses `openapi` for an application's.

  `ehos.bundle/v3` adds `assistant`, an application's assistant document, `ehos.assistant.json`
  at the bundle's root (D-214); whoever reads the manifest refuses it for a utility service's.

  `ehos.bundle/v4` adds `ei_export`, an application's export document, `ei_export.json` at the
  bundle's root (D-EI); whoever reads the manifest refuses it for a utility service's.

  It checks the index, never the files: whoever reads the files checks each against its size and
  digest.
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.Landscape, Ehos.Text]

  alias Ehos.Applications.EhosYaml.Schema
  alias Ehos.Landscape

  # Oldest first, as written: a list, so no sort puts ehos.bundle/v10 before ehos.bundle/v2.
  @versions [
    {"ehos.bundle/v1", "v1.json"},
    {"ehos.bundle/v2", "v2.json"},
    {"ehos.bundle/v3", "v3.json"},
    {"ehos.bundle/v4", "v4.json"}
  ]
  @dir Path.expand("../../priv/schemas/ehos.bundle", __DIR__)

  for {_version, file} <- @versions, do: @external_resource(Path.join(@dir, file))

  @schemas Map.new(@versions, fn {version, file} ->
             {version, @dir |> Path.join(file) |> File.read!() |> Jason.decode!()}
           end)

  @typedoc """
  One reason an index is refused: the path of the value it is about, as its keys and indexes from
  the top (`[]` for the index as a whole), and what is wrong with it. `line` is always nil.
  """
  @type error :: %{path: [String.t() | non_neg_integer()], line: nil, message: String.t()}

  @fields ~w(schema manifest graph assistant openapi ei_export)
  # More keys than any version names is refused before the schema reads them, whatever they are.
  @max_keys 8
  @max_reasons 50
  @max_length 256

  @doc "The versions of `bundle.json` EHOS reads, oldest first."
  @spec versions() :: [String.t()]
  def versions, do: for({version, _file} <- @versions, do: version)

  @documents Map.new(@versions, fn {version, file} ->
               {version, @dir |> Path.join(file) |> File.read!()}
             end)

  @doc "The JSON Schema of a version as its bytes, as `priv/schemas/` holds them, to serve."
  @spec schema_document(String.t()) :: {:ok, binary()} | :error
  def schema_document(version), do: Map.fetch(@documents, version)

  @doc "The JSON Schema of a version, as `priv/schemas/` holds it."
  @spec schema(String.t()) :: {:ok, map()} | :error
  def schema(version), do: Map.fetch(@schemas, version)

  @doc """
  `{:ok, index}` for a decoded `bundle.json` its version's schema and the rules beside it take, or
  `{:error, reasons}`, each at the path of the value it is about. One without `schema`, or with one
  EHOS does not read, is refused before any schema reads it, and so is a list or a mapping far
  past what a version takes, with one reason at its place. At most 50 reasons are given, in the
  order found, and then one more saying how many were left out; each part of a path and each
  message is cut to 256 characters.
  """
  @spec validate(term()) :: {:ok, map()} | {:error, [error()]}
  def validate(index) do
    case check(index) do
      {:ok, index} -> {:ok, index}
      {:error, reasons} -> {:error, finish(reasons)}
    end
  end

  defp check(%{"schema" => version} = index) when is_map_key(@schemas, version) do
    schema = Map.fetch!(@schemas, version)

    # A built root holds compiled patterns, which a module attribute cannot, so it is built at
    # each read, in under a millisecond.
    with :ok <- bounded(index),
         # As written, not as JSV casts it: JSV gives 1.0 back as 1.
         :ok <- integers(index),
         {:ok, index} <- Schema.validate(index, Schema.build!(schema), schema, %{}),
         :ok <- total(index),
         :ok <- once(index) do
      {:ok, index}
    end
  end

  defp check(%{"schema" => _other}),
    do:
      refused(
        ["schema"],
        "must be a version of bundle.json EHOS reads: #{Enum.join(versions(), ", ")}"
      )

  defp check(%{}), do: refused(["schema"], "is required")
  defp check(_other), do: refused([], "must be a mapping of keys to values")

  # The reasons are found by walking the document from its root, once each: a list or a mapping
  # far past what a version takes is refused before the schema reads it, so a body of wrong
  # entries costs what 512 of them do.
  defp bounded(index) do
    cond do
      map_size(index) > @max_keys ->
        refused([], "must hold #{Enum.join(@fields, ", ")} and nothing else")

      is_list(index["graph"]) and length(index["graph"]) > Landscape.max_documents() ->
        refused(["graph"], "must list at most #{Landscape.max_documents()}")

      Enum.any?(files(index), &(is_map(&1) and map_size(&1) > @max_keys)) ->
        refused([], "a file must hold path, bytes and sha256 and nothing else")

      true ->
        :ok
    end
  end

  # JSON Schema's integer takes 1.0; a size is compared with a file's, byte for byte.
  defp integers(index) do
    if Enum.all?(files(index), &(not is_map(&1) or not is_float(&1["bytes"]))),
      do: :ok,
      else: refused([], "a file's bytes must be written as an integer, without a fraction")
  end

  # In a stable order, at most `@max_reasons`, each cut, as a manifest's are.
  defp finish(reasons) do
    reasons =
      reasons
      |> Enum.map(fn reason ->
        %{
          reason
          | path: Enum.map(reason.path, &cut/1),
            message: Ehos.Text.cut(reason.message, @max_length)
        }
      end)
      |> Enum.uniq()

    case Enum.split(reasons, @max_reasons) do
      {listed, []} ->
        listed

      {listed, rest} ->
        listed ++ [%{path: [], line: nil, message: "and #{length(rest)} more, not listed"}]
    end
  end

  defp cut(part) when is_binary(part), do: Ehos.Text.cut(part, @max_length)
  defp cut(part), do: part

  defp total(%{"graph" => graph}) do
    max = Landscape.max_total_bytes()

    if graph |> Enum.map(& &1["bytes"]) |> Enum.sum() > max,
      do: refused(["graph"], "must hold at most #{max} bytes of graph documents in all"),
      else: :ok
  end

  # Paths are compared as a file system that ignores case would, so that two names cannot be one
  # file where the bundle is unpacked.
  defp once(index) do
    paths = Enum.map(files(index), &String.downcase(&1["path"]))

    if length(Enum.uniq(paths)) == length(paths),
      do: :ok,
      else: refused(["graph"], "must name each path once")
  end

  # Each file the index names, those a version does not take included, before the schema reads it.
  defp files(index) do
    [index["manifest"] | List.wrap(index["graph"])] ++
      List.wrap(index["assistant"]) ++
      List.wrap(index["openapi"]) ++ List.wrap(index["ei_export"])
  end

  defp refused(path, message), do: {:error, [%{path: path, line: nil, message: message}]}
end

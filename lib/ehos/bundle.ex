defmodule Ehos.Bundle do
  @moduledoc """
  A bundle's index, `bundle.json` (D-146): the files a deployment of one image takes, written
  together by `mix eh_os_contract.bundle` beside that image, each named by its path, its size and
  its SHA-256. `docs/bundle.md` says what a bundle is and who reads it.

  EHOS owns the format. Each version is a JSON Schema in `priv/schemas/ehos.bundle/`, frozen once
  released and copied unchanged into eh-os-contract, which checks what it writes against it.
  Beside the schema, `validate/1` keeps the two rules a schema cannot state: the graph documents
  hold at most `Ehos.Landscape.max_total_bytes/0` in all, and no path is named twice.

  It checks the index, never the files: whoever reads the files checks each against its size and
  digest.
  """

  alias Ehos.Applications.EhosYaml.Schema
  alias Ehos.Landscape

  @versions %{"ehos.bundle/v1" => "v1.json"}
  @dir Path.expand("../../priv/schemas/ehos.bundle", __DIR__)

  for {_version, file} <- @versions, do: @external_resource(Path.join(@dir, file))

  @schemas Map.new(@versions, fn {version, file} ->
             {version, @dir |> Path.join(file) |> File.read!() |> Jason.decode!()}
           end)

  @type error :: Schema.error()

  @doc "The versions of `bundle.json` EHOS reads."
  @spec versions() :: [String.t()]
  def versions, do: @versions |> Map.keys() |> Enum.sort()

  @doc "The JSON Schema of a version, as `priv/schemas/` holds it."
  @spec schema(String.t()) :: {:ok, map()} | :error
  def schema(version), do: Map.fetch(@schemas, version)

  @doc """
  `{:ok, index}` for a decoded `bundle.json` its version's schema and the rules beside it take, or
  `{:error, reasons}`, each at the path of the value it is about. One without `schema`, or with one
  EHOS does not read, is refused before any schema reads it.
  """
  @spec validate(term()) :: {:ok, map()} | {:error, [error()]}
  def validate(%{"schema" => version} = index) when is_map_key(@schemas, version) do
    schema = Map.fetch!(@schemas, version)

    # A built root holds compiled patterns, which a module attribute cannot, so it is built at
    # each read, in under a millisecond.
    with {:ok, index} <- Schema.validate(index, Schema.build!(schema), schema, %{}),
         :ok <- total(index),
         :ok <- once(index) do
      {:ok, index}
    end
  end

  def validate(%{"schema" => _other}),
    do:
      refused(
        ["schema"],
        "must be a version of bundle.json EHOS reads: #{Enum.join(versions(), ", ")}"
      )

  def validate(%{}), do: refused(["schema"], "is required")
  def validate(_other), do: refused([], "must be a mapping of keys to values")

  defp total(%{"graph" => graph}) do
    max = Landscape.max_total_bytes()

    if graph |> Enum.map(& &1["bytes"]) |> Enum.sum() > max,
      do: refused(["graph"], "must hold at most #{max} bytes of graph documents in all"),
      else: :ok
  end

  # Paths are compared as a file system that ignores case would, so that two names cannot be one
  # file where the bundle is unpacked.
  defp once(%{"manifest" => manifest, "graph" => graph}) do
    paths = Enum.map([manifest | graph], &String.downcase(&1["path"]))

    if length(Enum.uniq(paths)) == length(paths),
      do: :ok,
      else: refused(["graph"], "must name each path once")
  end

  defp refused(path, message), do: {:error, [%{path: path, line: nil, message: message}]}
end

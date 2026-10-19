defmodule Ehos.Landscape.Document do
  @moduledoc """
  Reads one domain's graph document, the `graph.v1` document an application's pipeline writes
  with `mix eh_os_contract.graph --domain <name>`, as EHOS will take it with a deployment (D-123,
  #702).

  An application wrote the document, so nothing in it is trusted. `read/2` takes the
  application's name and the document's bytes, and in this order:

  1. refuses more than `max_bytes/0`, then decodes it;
  2. bounds it before anything else reads it: at most `max_depth/0` levels, `max_items/0` entries
     in a list and `max_keys/0` keys in an object;
  3. refuses a NUL anywhere, which EHOS cannot store (D-49);
  4. reads its version from `schema`, `eh_os_contract.graph.v<n>` with `<n>` from 1 to 9999 in
     ASCII digits and no leading zero, and skips any version but 1, refusing what is not of that
     form;
  5. refuses a document of version 1 that is not a domain's;
  6. drops what EHOS's copy of the format (`priv/schemas/graph.v1.json`) does not know, at every
     level: a key and a kind of node or relation alone, and a value outside an enum with the entry
     of a list it is in, a node, a relation or an actor's capability, and the relations to a node
     dropped with the node;
  7. validates what is left against the copy;
  8. refuses a document that publishes when its domain is not the one named as the application, or
     that publishes under a name not beginning with the application's name and a dot;
  9. names what it keeps by the digest of its canonical form (JCS), never by the document's own.

  A refusal gives at most `max_reasons/0` reasons, each at most `max_reason_length/0` characters,
  as a manifest's does.
  """

  alias Ehos.Applications.Manifest

  @copy "priv/schemas/graph.v1.json"
  @external_resource @copy
  @schema @copy |> File.read!() |> Jason.decode!()
  @defs @schema["$defs"]
  @root @defs["domain_document"]

  # The largest document of eh-os-contract's fixtures is 22 KB, a domain of 30 nodes; a domain of
  # a few hundred contracts stays well under this, the manifest's own bound.
  @max_bytes 1_048_576
  # A domain document nests 8 levels in the fixtures; a field's type may nest lists in lists, so
  # the bound leaves room for those and no more.
  @max_depth 32
  # The longest list in the fixtures has 9 entries. A domain with thousands of contracts would be
  # a different picture; a reason about an entry finds it by its index, so this bounds that work.
  @max_items 10_000
  # The format's objects have at most 15 known keys; anything past this is not a graph document.
  @max_keys 1_000
  @max_reasons 50
  @max_reason_length 256

  @version ~r/\Aeh_os_contract\.graph\.v([1-9][0-9]{0,3})\z/

  # What failed inside a value is reported there; these report it again at every value around it.
  @enclosing [:properties, :items, :additionalProperties, :"$ref", :allOf, :oneOf, :anyOf]

  @type kept :: %{document: map(), digest: String.t(), domain: String.t()}

  @doc "At most this many bytes are read of one document."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "A document nesting deeper than this many levels is refused."
  @spec max_depth() :: pos_integer()
  def max_depth, do: @max_depth

  @doc "A list of more than this many entries is refused."
  @spec max_items() :: pos_integer()
  def max_items, do: @max_items

  @doc "An object of more than this many keys is refused."
  @spec max_keys() :: pos_integer()
  def max_keys, do: @max_keys

  @doc "A refusal gives at most this many reasons."
  @spec max_reasons() :: pos_integer()
  def max_reasons, do: @max_reasons

  @doc "Each reason of a refusal is at most this many characters."
  @spec max_reason_length() :: pos_integer()
  def max_reason_length, do: @max_reason_length

  @doc """
  What EHOS keeps of `bytes`, a domain's graph document sent by the application named
  `application`; `{:skipped, version}` for a document of another version of the format, of which
  EHOS keeps only that number; or the reasons it is refused.
  """
  @spec read(String.t(), binary()) ::
          {:ok, kept()} | {:skipped, pos_integer()} | {:error, [String.t()]}
  def read(_application, bytes) when byte_size(bytes) > @max_bytes,
    do:
      refuse([
        "the graph document is #{byte_size(bytes)} bytes; at most #{@max_bytes} are accepted"
      ])

  def read(application, bytes) when is_binary(application) and is_binary(bytes) do
    with {:ok, decoded} <- decode(bytes),
         :ok <- within_bounds(decoded),
         :ok <- storable(decoded),
         {:ok, 1} <- version(decoded),
         :ok <- domain(decoded),
         {:ok, kept} <- prune_document(decoded),
         :ok <- validate(kept),
         :ok <- publisher(application, kept) do
      {:ok, %{document: kept, digest: digest(kept), domain: kept["name"]}}
    else
      {:ok, version} when is_integer(version) -> {:skipped, version}
      {:error, reasons} -> refuse(reasons)
    end
  end

  defp decode(bytes) do
    case Jason.decode(bytes) do
      {:ok, %{} = decoded} ->
        {:ok, decoded}

      {:ok, _other} ->
        {:error, ["the graph document must be a JSON object"]}

      # Jason quotes the token it stopped at, which can be thousands of characters.
      {:error, error} ->
        {:error, ["the graph document is not JSON: #{Exception.message(error)}"]}
    end
  end

  # The walk stops at the first bound passed, so its own work is bounded by them.
  defp within_bounds(decoded) do
    case bounds(decoded, "", 1) do
      nil -> :ok
      reason -> {:error, [reason]}
    end
  end

  defp bounds(value, at, depth) when (is_map(value) or is_list(value)) and depth > @max_depth,
    do: "#{place(at)} nests deeper than #{@max_depth} levels"

  defp bounds(list, at, _depth) when is_list(list) and length(list) > @max_items,
    do: "#{place(at)} is a list of #{length(list)} entries; at most #{@max_items} are accepted"

  defp bounds(list, at, depth) when is_list(list) do
    list
    |> Enum.with_index()
    |> Enum.find_value(fn {item, index} -> bounds(item, "#{at}/#{index}", depth + 1) end)
  end

  defp bounds(map, at, _depth) when is_map(map) and map_size(map) > @max_keys,
    do: "#{place(at)} has #{map_size(map)} keys; at most #{@max_keys} are accepted"

  defp bounds(map, at, depth) when is_map(map),
    do: Enum.find_value(map, fn {key, value} -> bounds(value, "#{at}/#{key}", depth + 1) end)

  defp bounds(_scalar, _at, _depth), do: nil

  # D-49: a refusal's reasons quote the document's own values, and a NUL would end the record of the
  # refusal before its row, so such a document is refused by a reason that quotes nothing.
  defp storable(decoded) do
    if Ehos.Text.all_storable?(decoded),
      do: :ok,
      else:
        {:error, ["the graph document holds a NUL character (\\u0000), which EHOS cannot store"]}
  end

  defp version(%{"schema" => schema}) when is_binary(schema) do
    case Regex.run(@version, schema) do
      [_, number] ->
        {:ok, String.to_integer(number)}

      nil ->
        {:error,
         [
           "schema is #{inspect(schema)}; a graph document names eh_os_contract.graph.v<n>, " <>
             "<n> from 1 to 9999"
         ]}
    end
  end

  defp version(_decoded),
    do: {:error, ["the graph document names no schema, eh_os_contract.graph.v<n>"]}

  defp domain(%{"kind" => "domain"}), do: :ok

  defp domain(%{"kind" => kind}),
    do: {:error, ["kind is #{inspect(kind)}; EHOS takes a domain's graph document alone"]}

  defp domain(_decoded), do: {:error, ["the graph document names no kind; EHOS takes a domain's"]}

  # D-123: graph.v1 grows only by addition, so a newer engine's document is taken, and what the
  # copy does not know is dropped rather than refused. Bounded by `within_bounds/1` already.
  defp prune_document(decoded) do
    case prune(decoded, @root) do
      {:ok, kept} -> {:ok, drop_dangling(decoded, kept)}
      :drop -> {:error, ["the graph document needs a value EHOS does not know"]}
    end
  end

  defp prune(value, %{"$ref" => "#/$defs/" <> name}), do: prune(value, Map.fetch!(@defs, name))

  defp prune(value, %{"const" => const}), do: if(value == const, do: {:ok, value}, else: :drop)

  defp prune(value, %{"enum" => enum}) when is_binary(value) or is_number(value) or is_nil(value),
    do: if(value in enum, do: {:ok, value}, else: :drop)

  defp prune(value, %{"oneOf" => branches}) do
    case Enum.find(branches, &branch?(value, &1)) do
      nil -> {:ok, value}
      branch -> prune(value, branch)
    end
  end

  # A value the copy does not know drops the object it is in, whether or not the key is required,
  # and so up to the entry of a list that holds it: a node, a relation, an actor's capability. A
  # key the copy does not know is dropped alone.
  defp prune(%{} = object, %{"properties" => properties} = schema) do
    extra = Map.get(schema, "additionalProperties", true)
    prune_entries(object, &known(&1, properties, extra))
  end

  defp prune(%{} = object, %{"additionalProperties" => %{} = extra}),
    do: prune_entries(object, fn _key -> extra end)

  defp prune(list, %{"items" => items}) when is_list(list) do
    kept =
      Enum.flat_map(list, fn item ->
        case prune(item, items) do
          {:ok, pruned} -> [pruned]
          :drop -> []
        end
      end)

    {:ok, kept}
  end

  # A value of the wrong type is left for the schema to refuse: no known key of the wrong type is
  # kept, but it is told why.
  defp prune(value, _schema), do: {:ok, value}

  defp prune_entries(object, schema_of) do
    Enum.reduce_while(object, {:ok, %{}}, fn {key, value}, {:ok, kept} ->
      with %{} = property <- schema_of.(key),
           {:ok, pruned} <- prune(value, property) do
        {:cont, {:ok, Map.put(kept, key, pruned)}}
      else
        nil -> {:cont, {:ok, kept}}
        :drop -> {:halt, :drop}
      end
    end)
  end

  defp known(key, properties, extra) do
    case properties do
      %{^key => property} -> property
      _unknown when is_map(extra) -> extra
      _unknown -> nil
    end
  end

  # The format's one oneOf, a field's type, is told apart by what each branch requires.
  defp branch?(value, %{"type" => "string"}), do: is_binary(value)

  defp branch?(%{} = value, %{"type" => "object", "required" => required}),
    do: Enum.all?(required, &Map.has_key?(value, &1))

  defp branch?(_value, _branch), do: false

  # A relation to a node dropped above would point at nothing, so it goes with the node.
  defp drop_dangling(decoded, kept) do
    dropped = MapSet.difference(node_ids(decoded), node_ids(kept))

    case {MapSet.size(dropped), kept} do
      {0, _kept} ->
        kept

      {_some, %{"relations" => %{} = relations}} ->
        Map.put(
          kept,
          "relations",
          Map.new(relations, fn {type, list} ->
            {type, if(is_list(list), do: Enum.reject(list, &points_at?(&1, dropped)), else: list)}
          end)
        )

      {_some, _no_relations} ->
        kept
    end
  end

  defp node_ids(%{"nodes" => %{} = nodes}) do
    for {_kind, list} when is_list(list) <- nodes,
        %{"id" => id} when is_binary(id) <- list,
        into: MapSet.new(),
        do: id
  end

  defp node_ids(_document), do: MapSet.new()

  defp points_at?(%{} = relation, dropped),
    do: Enum.any?(["from", "to", "event"], &MapSet.member?(dropped, Map.get(relation, &1)))

  defp points_at?(_relation, _dropped), do: false

  defp validate(kept) do
    case JSV.validate(kept, root()) do
      {:ok, _valid} -> :ok
      {:error, error} -> {:error, reasons(error)}
    end
  end

  # Built once: JSV's root holds references, which a module attribute cannot.
  defp root do
    case :persistent_term.get({__MODULE__, :root}, nil) do
      nil ->
        root =
          JSV.build!(Map.put(@schema, "$ref", "#/$defs/domain_document") |> Map.delete("oneOf"))

        :persistent_term.put({__MODULE__, :root}, root)
        root

      root ->
        root
    end
  end

  defp reasons(error) do
    error
    |> JSV.normalize_error()
    |> Map.fetch!(:details)
    |> Enum.flat_map(fn unit ->
      for %{kind: kind, message: message} <- unit.errors,
          kind not in @enclosing,
          do: "#{place(unit.instanceLocation)}: #{message}"
    end)
    |> Enum.uniq()
  end

  defp publisher(application, %{"name" => name, "nodes" => nodes, "relations" => relations}) do
    publications = Map.new(nodes["publication"], &{&1["id"], &1["name"]})
    published = Enum.map(relations["publishes"], &Map.get(publications, &1["to"], &1["to"]))
    prefix = application <> "."

    cond do
      published == [] ->
        :ok

      name != application ->
        {:error,
         [
           "the domain #{inspect(name)} publishes, and only the domain named as the application, " <>
             "#{inspect(application)}, may"
         ]}

      true ->
        case Enum.reject(published, &String.starts_with?(&1, prefix)) do
          [] ->
            :ok

          others ->
            {:error,
             for(
               other <- Enum.uniq(others),
               do:
                 "it publishes under #{inspect(other)}, which does not begin with #{inspect(prefix)}"
             )}
        end
    end
  end

  defp digest(kept), do: kept |> Jcs.encode() |> Manifest.digest()

  defp place(at) when at in ["", "#"], do: "the document"
  defp place("#" <> at), do: at
  defp place(at), do: at

  defp refuse(reasons) do
    {:error,
     reasons
     |> Enum.take(@max_reasons)
     |> Enum.map(&Ehos.Text.cut(&1, @max_reason_length))}
  end
end

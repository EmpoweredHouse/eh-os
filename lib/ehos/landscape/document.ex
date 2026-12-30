defmodule Ehos.Landscape.Document do
  @moduledoc """
  Reads one graph document, the `graph.v1` document an application's pipeline writes with
  `mix ehos_contract.graph`, as EHOS takes it with a deployment: a domain's (D-123), or a
  contract's or a process module's (D-134).

  An application wrote the document, so nothing in it is trusted. `read/2` takes the
  application's name and the document's bytes, and in this order:

  1. refuses more than `max_bytes/0`, then decodes it;
  2. refuses a NUL anywhere, which EHOS cannot store, before any reason quotes the document;
  3. bounds it before anything else reads it: at most `max_depth/0` levels, `max_items/0` entries
     in a list, `max_keys/0` keys in an object and `max_values/0` lists and objects in all, and,
     once its version and kind are known, `max_entry_values/0` values of every kind in one node,
     relation or scenario;
  4. reads its version from `schema`, `ehos_contract.graph.v<n>`, or `eh_os_contract.graph.v<n>`
     under the library's earlier name, with `<n>` from 1 to 9999 in ASCII digits and no leading
     zero, and skips any version but the pinned schema's, 1, refusing what is not of that form;
     a document of version 1 is read under the name the schema EHOS pins gives it, whichever the
     application wrote, so both spellings of one document keep one digest while that pin stands
     (moving the pin to a schema of the other name changes every document's digest once);
  5. refuses a document of version 1 that is not a domain's, a contract's or a process module's,
     and reads each against its own definition in the schema;
  6. drops what the format's schema, as the `ehos_contract_graph` EHOS pins carries it
     (`EhosContract.GraphRenderer.schema_path/0`), does not know: a key, and a kind of node or
     relation, alone; a node or relation holding a value the schema does not know,
     anywhere inside it, whole; and then every node and relation that names one dropped, so nothing
     kept points at nothing;
  7. validates what is left against the schema, node by node and relation by relation, and stops at
     `max_reasons/0` reasons;
  8. refuses two nodes of one id, a `publishes` relation, or a contract's `published_as`, to no
     publication, a domain's document that publishes when its domain is not the one named as the
     application, and one that publishes under a name not beginning with the application's name
     and a dot; whether a contract's domain is the application's is
     `Ehos.Landscape.read/2`'s to check, beside the domain's document;
  9. names what it keeps by the digest of its canonical form (JCS), never by the document's own.

  A refusal gives at least one reason and at most `max_reasons/0`, each at most
  `max_reason_length/0` characters, as a manifest's does.
  """

  alias Ehos.Applications.Manifest

  # #701: the schema of the package that draws the documents, read when EHOS is compiled, so moving
  # its pin is all a newer format needs.
  @source EhosContract.GraphRenderer.schema_path()
  @external_resource @source
  @schema @source |> File.read!() |> Jason.decode!()
  # D-EI: kept with each document, so that the domain feed knows two documents pruned alike.
  @schema_digest "sha256:" <>
                   Base.encode16(:crypto.hash(:sha256, File.read!(@source)), case: :lower)
  @defs @schema["$defs"]
  # D-134: a domain's document, and a contract's and a process module's, each read against its own
  # definition. A form is that definition, the sections of lists it holds (a contract's scenarios
  # beside its nodes and relations), and the item definition of each kind in each section.
  @forms (for {kind, def} <- [
                {"domain", "domain_document"},
                {"contract", "contract_document"},
                {"process", "process_document"}
              ],
              into: %{} do
            properties = @defs[def]["properties"]
            sections = Enum.filter(~w(nodes relations scenarios), &Map.has_key?(properties, &1))

            entries =
              for section <- sections, into: %{} do
                {section,
                 Map.new(properties[section]["properties"], fn {kind, list} ->
                   "#/$defs/" <> name = list["items"]["$ref"]
                   {kind, name}
                 end)}
              end

            {kind, %{def: def, root: @defs[def], sections: sections, entries: entries}}
          end)

  # The largest document of ehos_contract's fixtures is 22 KB, a domain of 30 nodes; a domain of
  # a few hundred contracts stays well under this, the manifest's own bound.
  @max_bytes 1_048_576
  # A domain document nests 8 levels in the fixtures; a field's type may nest lists in lists, so
  # the bound leaves room for those and no more.
  @max_depth 32
  # The longest list in the fixtures has 9 entries.
  @max_items 10_000
  # The format's objects have at most 15 known keys.
  @max_keys 1_000
  # The fixtures hold at most 176 lists and objects in all, and 55 values in one node. JSV's
  # account of the values it finds wrong in one node or relation costs in proportion to how many
  # there are, and validation stops at the reasons enough, so the whole document is bounded in lists
  # and objects, and each node or relation in values of every kind: one entity of 9,000 wrong
  # fields took 1.5 s before it, an actor of 30,000 numbers 0.8 s, and a megabyte of wrong field
  # types 16 s before both (#702).
  @max_values 20_000
  @max_entry_values 2_000
  @max_reasons 50
  @max_reason_length 256

  # #963: the contract library is renamed from eh_os_contract to ehos_contract. An application
  # publishes under the name its release writes, and EHOS takes both for good: the documents of
  # past deployments keep the old one.
  @libraries ["ehos_contract", "eh_os_contract"]
  @version Regex.compile!(
             "\\A(?:#{Enum.map_join(@libraries, "|", &Regex.escape/1)})\\.graph\\.v([1-9][0-9]{0,3})\\z"
           )
  # The name the pinned schema holds every document of version 1 to, one for all three kinds.
  # A pinned schema that names it other than by one `const` fails the build, rather than refusing
  # every document.
  [name] = Enum.uniq(for {_kind, form} <- @forms, do: form.root["properties"]["schema"]["const"])
  true = is_binary(name)
  @name name
  # The one version read, the pinned schema's; every other is skipped (D-123).
  [_name, number] = Regex.run(@version, name)
  @read String.to_integer(number)
  @versions for(library <- @libraries, do: "#{library}.graph/v#{@read}")

  # What failed inside a value is reported there; these report it again at every value around it.
  # A oneOf is kept: what failed in its branches is not a unit of its own.
  @enclosing [:properties, :items, :additionalProperties, :"$ref", :allOf]

  @typedoc """
  What is kept of a document, and what places it among a deployment's others: its `kind`; a
  contract's or a process module's id as `name`; its domain's name as `domain`, which a contract's
  or a process module's document does not give, so `Ehos.Landscape.read/2` fills it in; its
  domain's `module`; and whether it `publishes`.
  """
  @type kept :: %{
          document: map(),
          digest: String.t(),
          kind: String.t(),
          name: String.t() | nil,
          domain: String.t() | nil,
          module: String.t(),
          publishes: boolean()
        }

  @doc """
  The versions of the format EHOS reads, as interfaces are named (D-91): the pinned schema's, under
  the contract library's name and its earlier one (#963). A document names its version as
  `ehos_contract.graph.v1`, and the interface is `ehos_contract.graph/v1`. A document of any other
  version is skipped, and its deployment kept (D-123).

      iex> Ehos.Landscape.Document.versions()
      ["ehos_contract.graph/v1", "eh_os_contract.graph/v1"]
  """
  @spec versions() :: [String.t()]
  def versions, do: @versions

  @doc """
  The digest of the schema `read/2` prunes and validates a document with, `sha256:` and 64 hex
  digits, the one the pinned `ehos_contract_graph` carries (D-EI).
  """
  @spec schema_digest() :: String.t()
  def schema_digest, do: @schema_digest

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

  @doc "A document of more than this many lists and objects in all is refused."
  @spec max_values() :: pos_integer()
  def max_values, do: @max_values

  @doc "A node or a relation of more than this many values, of every kind, is refused."
  @spec max_entry_values() :: pos_integer()
  def max_entry_values, do: @max_entry_values

  @doc "A refusal gives at most this many reasons."
  @spec max_reasons() :: pos_integer()
  def max_reasons, do: @max_reasons

  @doc "Each reason of a refusal is at most this many characters."
  @spec max_reason_length() :: pos_integer()
  def max_reason_length, do: @max_reason_length

  @doc """
  What EHOS keeps of `bytes`, a graph document sent by the application named
  `application`; `{:skipped, version}` for a document of another version of the format, of which
  EHOS keeps only that number; or the reasons it is refused.
  """
  @spec read(String.t(), binary()) ::
          {:ok, kept()} | {:skipped, pos_integer()} | {:error, [String.t(), ...]}
  def read(_application, bytes) when byte_size(bytes) > @max_bytes,
    do:
      refuse([
        "the graph document is #{byte_size(bytes)} bytes; at most #{@max_bytes} are accepted"
      ])

  def read(application, bytes) when is_binary(application) and is_binary(bytes) do
    with {:ok, decoded} <- decode(bytes),
         :ok <- storable(decoded),
         :ok <- bounded(decoded),
         {:ok, @read} <- version(decoded),
         decoded = Map.put(decoded, "schema", @name),
         {:ok, kind, form} <- form(decoded),
         :ok <- entries_within_bounds(decoded, form),
         {:ok, kept} <- prune_document(decoded, form),
         :ok <- validate(kept, form),
         :ok <- unique_ids(kept),
         :ok <- publisher(application, kind, kept) do
      {:ok, described(kind, kept)}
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

      # Jason names the position and the byte it stopped at, never a long token.
      {:error, error} ->
        {:error, ["the graph document is not JSON: #{Exception.message(error)}"]}
    end
  end

  # D-49: a refusal's reasons quote the document's own keys and values, and a NUL would end the
  # record of the refusal before its row, so such a document is refused first, by a reason that
  # quotes nothing. The walk is tail-recursive, so any depth is safe.
  defp storable(decoded) do
    if Ehos.Text.all_storable?(decoded),
      do: :ok,
      else:
        {:error, ["the graph document holds a NUL character (\\u0000), which EHOS cannot store"]}
  end

  @doc """
  `:ok` for a decoded document within D-123's bounds of depth, entries, keys and lists and objects
  in all (`max_depth/0`, `max_items/0`, `max_keys/0`, `max_values/0`), or the one reason the first
  bound passed gives, at the place of the value it is about. Another document an application
  sends beside its graph documents, its assistant document, is bounded by it too (D-214).
  """
  @spec bounded(term()) :: :ok | {:error, [String.t(), ...]}
  # The walk stops at the first bound passed, so its own work is bounded by them; the path to a
  # value is kept as a reversed list and written out only for the reason.
  def bounded(decoded) do
    case bounds([{decoded, [], 1}], 0) do
      :ok -> :ok
      {reason, path} -> {:error, ["#{place(path)} #{reason}"]}
    end
  end

  defp bounds([], _values), do: :ok

  defp bounds([{value, path, depth} | rest], values) when is_map(value) or is_list(value) do
    cond do
      values >= @max_values ->
        {"holds more than #{@max_values} lists and objects in all", []}

      depth > @max_depth ->
        {"nests deeper than #{@max_depth} levels", path}

      is_list(value) and length(value) > @max_items ->
        {"is a list of #{length(value)} entries; at most #{@max_items} are accepted", path}

      is_map(value) and map_size(value) > @max_keys ->
        {"has #{map_size(value)} keys; at most #{@max_keys} are accepted", path}

      true ->
        bounds(children(value, path, depth) ++ rest, values + 1)
    end
  end

  defp bounds([_scalar | rest], values), do: bounds(rest, values)

  defp children(list, path, depth) when is_list(list) do
    {children, _index} =
      Enum.reduce(list, {[], 0}, fn item, {acc, index} ->
        {[{item, [index | path], depth + 1} | acc], index + 1}
      end)

    children
  end

  defp children(map, path, depth),
    do: Enum.map(map, fn {key, value} -> {value, [key | path], depth + 1} end)

  defp version(%{"schema" => schema}) when is_binary(schema) do
    case Regex.run(@version, schema) do
      [_, number] ->
        {:ok, String.to_integer(number)}

      nil ->
        {:error,
         [
           "schema is #{inspect(schema)}; a graph document names ehos_contract.graph.v<n> " <>
             "(or eh_os_contract.graph.v<n>), <n> from 1 to 9999"
         ]}
    end
  end

  defp version(_decoded),
    do: {:error, ["the graph document names no schema, ehos_contract.graph.v<n>"]}

  defp form(%{"kind" => kind}) when is_map_key(@forms, kind), do: {:ok, kind, @forms[kind]}

  defp form(%{"kind" => kind}),
    do:
      {:error,
       [
         "kind is #{inspect(kind)}; EHOS takes a domain's, a contract's or a process module's " <>
           "graph document"
       ]}

  defp form(_decoded),
    do: {:error, ["the graph document names no kind: domain, contract or process"]}

  # What `Ehos.Landscape.read/2` needs of a document to place it among the others a deployment
  # carries: a contract's or a process module's names its domain only by module, and the domain's
  # name is filled in from the domain's document there.
  defp described("domain", kept),
    do: %{
      document: kept,
      digest: digest(kept),
      kind: "domain",
      name: nil,
      domain: kept["name"],
      module: kept["domain"],
      publishes: kept["relations"]["publishes"] != []
    }

  defp described(kind, kept),
    do: %{
      document: kept,
      digest: digest(kept),
      kind: kind,
      name: kept[kind],
      domain: nil,
      module: kept["domain"],
      publishes: Map.get(kept["relations"], "published_as", []) != []
    }

  defp entries_within_bounds(decoded, form) do
    too_large =
      Enum.find(entries(decoded, form), fn {_place, entry} ->
        values([entry], 0) > @max_entry_values
      end)

    case too_large do
      nil ->
        :ok

      {{section, kind, index}, _entry} ->
        {:error,
         [
           "#{place([index, kind, section])} holds more than #{@max_entry_values} values; a node " <>
             "or a relation may hold at most that many"
         ]}
    end
  end

  # Counted until past the bound, so the count costs no more than the bound.
  defp values(_rest, count) when count > @max_entry_values, do: count
  defp values([], count), do: count
  defp values([%{} = map | rest], count), do: values(Map.values(map) ++ rest, count + 1)
  defp values([list | rest], count) when is_list(list), do: values(list ++ rest, count + 1)
  defp values([_scalar | rest], count), do: values(rest, count + 1)

  # D-123: graph.v1 grows only by addition, so a newer engine's document is taken, and what the
  # schema does not know is dropped rather than refused. A node or a relation is the unit dropped
  # for a value: a node drawn without the value that made it what it is would draw something the
  # application did not say.
  defp prune_document(decoded, %{root: root, sections: sections} = form) do
    skeleton = Map.drop(decoded, sections)

    case prune(skeleton, Map.update!(root, "required", &(&1 -- sections))) do
      :drop ->
        {:error, ["the graph document holds a value EHOS does not know where it needs one"]}

      {:ok, kept} ->
        sections =
          for section <- sections,
              Map.has_key?(decoded, section),
              into: %{},
              do: {section, prune_section(decoded[section], form.entries[section])}

        {:ok, kept |> Map.merge(sections) |> drop_referring(decoded, form)}
    end
  end

  # A section that is not an object is kept as it came, for the schema to refuse.
  defp prune_section(%{} = section, entries) do
    for {kind, list} <- section, Map.has_key?(entries, kind), into: %{} do
      {kind, prune_entries(list, Map.fetch!(@defs, entries[kind]))}
    end
  end

  defp prune_section(other, _entries), do: other

  defp prune_entries(list, schema) when is_list(list) do
    Enum.flat_map(list, fn entry ->
      case prune(entry, schema) do
        {:ok, kept} -> [kept]
        :drop -> []
      end
    end)
  end

  defp prune_entries(other, _schema), do: other

  defp prune(value, %{"$ref" => "#/$defs/" <> name}), do: prune(value, Map.fetch!(@defs, name))

  defp prune(value, %{"const" => const}), do: if(value == const, do: {:ok, value}, else: :drop)

  defp prune(value, %{"enum" => enum}) when is_binary(value) or is_number(value) or is_nil(value),
    do: if(value in enum, do: {:ok, value}, else: :drop)

  # A field's type is a oneOf of shapes: a shape the schema does not know is a value it does not
  # know. A oneOf beside an object's properties, as a contract's documents have (D-134), only says
  # which of them are required, which the schema checks once what it does not know is dropped.
  defp prune(value, %{"oneOf" => branches} = schema) when not is_map_key(schema, "properties") do
    case Enum.find(branches, &branch?(value, &1)) do
      nil -> :drop
      branch -> prune(value, branch)
    end
  end

  defp prune(%{} = object, %{"properties" => properties} = schema) do
    extra = Map.get(schema, "additionalProperties", true)
    prune_object(object, &known(&1, properties, extra))
  end

  defp prune(%{} = object, %{"additionalProperties" => %{} = extra}),
    do: prune_object(object, fn _key -> extra end)

  # Inside a node or a relation, a value the schema does not know drops the list it is in, and so the
  # node or the relation.
  defp prune(list, %{"items" => items}) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, kept} ->
      case prune(item, items) do
        {:ok, pruned} -> {:cont, {:ok, [pruned | kept]}}
        :drop -> {:halt, :drop}
      end
    end)
    |> case do
      {:ok, kept} -> {:ok, Enum.reverse(kept)}
      :drop -> :drop
    end
  end

  # A value of the wrong type is left for the schema to refuse, with its reason.
  defp prune(value, _schema), do: {:ok, value}

  defp prune_object(object, schema_of) do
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

  # A field's type is a string, or an object told apart by the one key each branch requires.
  defp branch?(value, %{"type" => "string"}), do: is_binary(value)

  defp branch?(%{} = value, %{"type" => "object", "required" => required}),
    do: Enum.all?(required, &Map.has_key?(value, &1))

  defp branch?(_value, _branch), do: false

  # Whatever names a node dropped above would point at nothing: a relation to it, a context in its
  # subdomain, a value issued by it. So it goes too, and what names that, until nothing kept
  # names a node that is not kept. Each entry is read once, so this is linear in the document.
  defp drop_referring(kept, decoded, form) do
    dropped = MapSet.difference(ids(decoded), ids(kept))

    if MapSet.size(dropped) == 0 do
      kept
    else
      entries = Map.new(entries(kept, form))
      gone = cascade(MapSet.to_list(dropped), named_by(entries), entries, {dropped, MapSet.new()})

      Enum.reduce(form.sections, kept, &without_gone(&1, &2, gone))
    end
  end

  # Only a section the document has: none is added, so a missing one is still told it is missing.
  defp without_gone(section, document, gone) do
    case document do
      %{^section => kinds} -> Map.put(document, section, without(kinds, section, gone))
      _absent -> document
    end
  end

  defp entries(document, form) do
    for section <- form.sections,
        {kind, list} when is_list(list) <- section_of(document, section),
        {entry, index} <- Enum.with_index(list),
        do: {{section, kind, index}, entry}
  end

  defp section_of(document, section) do
    case Map.get(document, section) do
      %{} = kinds -> kinds
      _other -> %{}
    end
  end

  # Every string an entry holds, but its own id, is a name it may give another node.
  defp named_by(entries) do
    Enum.reduce(entries, %{}, fn {place, entry}, index ->
      entry
      |> strings_in()
      |> Enum.reduce(index, fn name, index -> Map.update(index, name, [place], &[place | &1]) end)
    end)
  end

  defp strings_in(%{} = entry) do
    own = Map.get(entry, "id")

    entry
    |> Map.delete("id")
    |> Map.values()
    |> strings([])
    |> Enum.reject(&(&1 == own))
    |> Enum.uniq()
  end

  defp strings_in(_entry), do: []

  defp strings([], acc), do: acc
  defp strings([value | rest], acc) when is_binary(value), do: strings(rest, [value | acc])
  defp strings([value | rest], acc) when is_list(value), do: strings(value ++ rest, acc)
  defp strings([%{} = value | rest], acc), do: strings(Map.values(value) ++ rest, acc)
  defp strings([_other | rest], acc), do: strings(rest, acc)

  # Each id is followed once, however many dropped nodes share it, so the work is linear.
  defp cascade([], _named_by, _entries, {_followed, gone}), do: gone

  defp cascade([id | ids], named_by, entries, {followed, gone}) do
    newly = Enum.reject(Map.get(named_by, id, []), &MapSet.member?(gone, &1))
    gone = Enum.reduce(newly, gone, &MapSet.put(&2, &1))

    more =
      for {"nodes", _kind, _index} = place <- newly,
          id = node_id(entries[place]),
          not MapSet.member?(followed, id),
          uniq: true,
          do: id

    cascade(
      more ++ ids,
      named_by,
      entries,
      {Enum.reduce(more, followed, &MapSet.put(&2, &1)), gone}
    )
  end

  defp node_id(%{"id" => id}) when is_binary(id), do: id
  defp node_id(_entry), do: nil

  defp without(%{} = section, name, gone) do
    Map.new(section, fn
      {kind, list} when is_list(list) ->
        kept =
          for {entry, index} <- Enum.with_index(list),
              not MapSet.member?(gone, {name, kind, index}),
              do: entry

        {kind, kept}

      other ->
        other
    end)
  end

  defp without(other, _name, _gone), do: other

  defp ids(document) do
    for {_kind, list} when is_list(list) <- section_of(document, "nodes"),
        %{"id" => id} when is_binary(id) <- list,
        into: MapSet.new(),
        do: id
  end

  # Validated part by part, the document's own keys first, then each node and relation against its
  # definition, stopping once there are reasons enough: JSV's account of a value it finds wrong
  # costs in proportion to how many it finds.
  defp validate(kept, form) do
    {root, keys} = schemas()

    skeleton = Enum.reduce(form.sections, kept, &emptied/2)

    parts =
      Stream.concat(
        [{skeleton, keys[form.def], []}],
        for(
          section <- form.sections,
          {kind, list} when is_list(list) <- section_of(kept, section),
          {entry, index} <- Enum.with_index(list),
          do: {entry, keys[form.entries[section][kind]], [index, kind, section]}
        )
      )

    case Enum.reduce_while(parts, [], &check(&1, &2, root)) do
      [] -> :ok
      reasons -> {:error, Enum.reverse(reasons)}
    end
  end

  # The document with each kind of node and relation left as an empty list, for its own keys.
  defp emptied(section, document) do
    case Map.get(document, section) do
      %{} = kinds -> Map.put(document, section, Map.new(kinds, &emptied_kind/1))
      _other -> document
    end
  end

  # A kind that is not a list is left as it is, for the schema to refuse.
  defp emptied_kind({kind, list}) when is_list(list), do: {kind, []}
  defp emptied_kind(other), do: other

  defp check({value, key, at}, reasons, root) do
    case JSV.validate(value, root, key: key) do
      {:ok, _valid} ->
        {:cont, reasons}

      {:error, error} ->
        reasons = Enum.reverse(reasons_of(error, at), reasons)
        if length(reasons) >= @max_reasons, do: {:halt, reasons}, else: {:cont, reasons}
    end
  end

  defp reasons_of(error, at) do
    reasons =
      error
      |> JSV.normalize_error()
      |> Map.fetch!(:details)
      |> Enum.flat_map(fn unit ->
        for %{kind: kind, message: message} <- unit.errors,
            kind not in @enclosing,
            do: "#{place(at, unit.instanceLocation)}: #{message}"
      end)
      |> Enum.uniq()

    case reasons do
      [] -> ["#{place(at)}: does not match graph.v1"]
      reasons -> reasons
    end
  end

  # Built once: JSV's root holds references, which a module attribute cannot. Two first calls at
  # once may both build it; the second put replaces the first, once per node.
  defp schemas do
    case :persistent_term.get({__MODULE__, :schemas}, nil) do
      nil ->
        schemas = build_schemas()
        :persistent_term.put({__MODULE__, :schemas}, schemas)
        schemas

      schemas ->
        schemas
    end
  end

  defp build_schemas do
    context = JSV.build_init!([])
    {root_key, _normal, context} = JSV.build_add!(context, Ehos.JsonSchema.ecma(@schema))
    {_key, context} = JSV.build_key!(context, root_key)

    names =
      for %{def: def, entries: entries} <- Map.values(@forms),
          name <- [def | Enum.flat_map(Map.values(entries), &Map.values/1)],
          do: name

    {keys, context} =
      Enum.map_reduce(Enum.uniq(names), context, fn name, context ->
        {key, context} = JSV.build_key!(context, JSV.Ref.parse!("#/$defs/#{name}", root_key))
        {{name, key}, context}
      end)

    {JSV.to_root!(context, root_key), Map.new(keys)}
  end

  defp unique_ids(kept) do
    {_seen, twice} =
      for {_kind, list} <- section_of(kept, "nodes"),
          %{"id" => id} <- list,
          reduce: {MapSet.new(), MapSet.new()} do
        {seen, twice} ->
          if MapSet.member?(seen, id),
            do: {seen, MapSet.put(twice, id)},
            else: {MapSet.put(seen, id), twice}
      end

    case twice |> Enum.sort() |> Enum.take(@max_reasons) do
      [] -> :ok
      ids -> {:error, for(id <- ids, do: "two nodes have the id #{inspect(id)}")}
    end
  end

  # D-123: a domain's `publishes` and a contract's `published_as` are each a name on the wire
  # under the application's. Whether a contract's domain is the one named as the application is
  # known only beside its domain's document (`Ehos.Landscape.read/2`). A process module publishes
  # nothing.
  defp publisher(_application, "process", _kept), do: :ok

  defp publisher(application, kind, %{"nodes" => nodes, "relations" => relations} = kept) do
    {relation, name} =
      if kind == "domain", do: {"publishes", kept["name"]}, else: {"published_as", application}

    publications = Map.new(nodes["publication"], &{&1["id"], &1["name"]})
    prefix = application <> "."

    reasons =
      for relation <- relations[relation],
          reason = publishing(relation, publications, name, application, prefix),
          uniq: true,
          do: reason

    case reasons do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp publishing(relation, publications, name, application, prefix) do
    case Map.fetch(publications, relation["to"]) do
      :error ->
        "it publishes to #{inspect(relation["to"])}, which is no publication of the document"

      {:ok, published} when name != application ->
        "the domain #{inspect(name)} publishes #{inspect(published)}, and only the domain named " <>
          "as the application, #{inspect(application)}, may"

      {:ok, published} ->
        if String.starts_with?(published, prefix),
          do: nil,
          else:
            "it publishes under #{inspect(published)}, which does not begin with #{inspect(prefix)}"
    end
  end

  defp digest(kept), do: kept |> Jcs.encode() |> Manifest.digest()

  # A path is written as a JSON pointer, `~` and `/` in a key escaped, and a key of anything but
  # plain characters quoted as Elixir writes a string, so it cannot carry a line break or a control
  # character into a reason.
  defp place([]), do: "the document"
  defp place(reversed), do: reversed |> Enum.reverse() |> pointer()

  defp place(at, "#" <> location), do: place(at, location)
  defp place([], ""), do: "the document"

  defp place(at, location) do
    inner = location |> String.split("/", trim: true) |> Enum.map(&unescape/1)
    pointer(Enum.reverse(at) ++ inner)
  end

  defp pointer(segments) do
    Enum.map_join(segments, fn
      index when is_integer(index) -> "/#{index}"
      key -> "/" <> segment(key)
    end)
  end

  defp segment(key) do
    escaped = key |> String.replace("~", "~0") |> String.replace("/", "~1")
    if escaped =~ ~r/\A[A-Za-z0-9_.:~-]+\z/, do: escaped, else: inspect(escaped)
  end

  defp unescape(segment), do: segment |> String.replace("~1", "/") |> String.replace("~0", "~")

  defp refuse(reasons) do
    {:error,
     reasons
     |> Enum.take(@max_reasons)
     |> Enum.map(&Ehos.Text.cut(&1, @max_reason_length))}
  end
end

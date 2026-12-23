defmodule Ehos.Assistants.Document do
  @moduledoc """
  Reads one assistant document, `ehos.assistant/v1`, as EHOS takes it with a deployment or a
  build: what the application opens to an AI assistant (D-214).

  The application wrote it, so nothing in it is trusted. `read/2` takes its bytes and the
  capabilities the manifest it came with offers, and in this order:

  1. refuses more than `max_bytes/0`, then decodes it;
  2. refuses a NUL anywhere, which EHOS cannot store, before any reason quotes the document;
  3. bounds it as D-123 bounds a graph document (`Ehos.Landscape.Document.bounded/1`), then by
     what the schema leaves to the platform and JSON Schema cannot count: at most
     `max_capabilities/0` capabilities, `max_fields/0` fields in one capability's input and output
     together, and a field's schema nested at most `max_nesting/0` deep;
  4. refuses a `$ref` or an `$id` anywhere, by name: the schema closes every object, so it would
     refuse one too, as a key it does not know; and guidance past `max_guidance/0` characters, by
     name, which the schema refuses only as a value that is neither text nor null;
  5. validates it against the schema, `priv/schemas/ehos.assistant/v1.json`, copied unchanged
     from ehos_contract;
  6. refuses a capability the manifest does not offer, or offers as another kind; a capability
     named twice; more than `max_featured/0` featured; a label, a field's title or an enum's
     member that is not a label as `Ehos.Text.label_refusal/1` reads one: longer than
     `max_label/0` characters or 2048 bytes, or with a control, format, line or paragraph separator
     or private-use character, or one a font may draw as nothing but one U+FE0F after a character
     that is not a space (D-220); and guidance or a description with any of those characters but a
     line feed or a tab, or with a character Unicode lets a font draw as nothing or has not
     assigned, which a person reviewing it does not see and an assistant reads;
  7. names what it keeps by the digest of its canonical form (JCS), as a graph document is.

  A refusal gives at least one reason and at most `max_reasons/0`, each at most
  `max_reason_length/0` characters, at the place of the value it is about.
  """

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml.Schema
  alias Ehos.Applications.Manifest
  alias Ehos.Landscape.Document, as: GraphDocument
  alias Ehos.Text

  @source Path.expand("../../../priv/schemas/ehos.assistant/v1.json", __DIR__)
  @external_resource @source
  # Built without its `$id`, so JSV names each place by a pointer of the schema itself, which the
  # reasons resolve; the file stays as ehos_contract released it.
  @schema @source |> File.read!() |> Jason.decode!() |> Map.delete("$id")
  # Built once, at compile time, as the ehos.yaml schemas are.
  @root Schema.build!(@schema)

  @max_bytes 1_048_576
  # D-214: what an assistant is offered as a tool of its own; the rest it finds by searching.
  @max_featured 5
  # D-214: what an assistant reads of one capability beyond its label and description.
  @max_guidance 1_000
  # A capability opens one of the manifest's, of which a real application has dozens.
  @max_capabilities 1_000
  # A command's or a query's input and output, every field at every depth counted.
  @max_fields 500
  # A field's schema in another's: a list of records of lists is three.
  @max_nesting 8
  @max_reasons 50
  @max_reason_length 256

  @kinds %{"command" => :command, "query" => :query, "record" => :record}

  # What a label refuses (`Ehos.Text.label_refusal/1`) but a line feed and a tab, and a character
  # Unicode assigns no meaning yet: text an assistant reads may run over lines, and holds nothing a
  # person who reviews it does not see (`Ehos.Text.hidden?/1`). U+FE0F after a letter may draw
  # nothing too: D-220 says what that leaves.

  # What a person reads as text in the review and an assistant reads as it is: each capability's
  # description and guidance, and each contract's and process's description, by section, with the
  # key that names an entry there.
  @texts [
    {"capabilities", "capability", ~w[description guidance]},
    {"contracts", "id", ["description"]},
    {"processes", "id", ["description"]}
  ]

  @typedoc "What is kept of a document: the document as decoded, and its digest."
  @type kept :: %{document: map(), digest: String.t()}

  @doc """
  The versions of the format EHOS reads, as interfaces are named (D-91): the one the schema it
  holds documents to names.

      iex> Ehos.Assistants.Document.versions()
      ["ehos.assistant/v1"]
  """
  @spec versions() :: [String.t()]
  def versions, do: [@schema["properties"]["schema"]["const"]]

  @doc "At most this many bytes are read of a document."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "A document featuring more capabilities than this is refused."
  @spec max_featured() :: pos_integer()
  def max_featured, do: @max_featured

  @doc "A capability's guidance longer than this many characters is refused."
  @spec max_guidance() :: pos_integer()
  def max_guidance, do: @max_guidance

  @doc "A document of more capabilities than this is refused."
  @spec max_capabilities() :: pos_integer()
  def max_capabilities, do: @max_capabilities

  @doc "A capability whose input and output hold more fields than this, in all, is refused."
  @spec max_fields() :: pos_integer()
  def max_fields, do: @max_fields

  @doc "A field's schema nesting deeper than this, its own level counted, is refused."
  @spec max_nesting() :: pos_integer()
  def max_nesting, do: @max_nesting

  @doc "A label, a field's title or an enum's member longer than this many characters is refused."
  @spec max_label() :: pos_integer()
  def max_label, do: Text.max_label()

  @doc "A refusal gives at most this many reasons."
  @spec max_reasons() :: pos_integer()
  def max_reasons, do: @max_reasons

  @doc "Each reason of a refusal is at most this many characters."
  @spec max_reason_length() :: pos_integer()
  def max_reason_length, do: @max_reason_length

  @doc """
  `document`, as kept, as an assistant is served it: read again with the rules `read/2` holds its
  text and its labels to now. A document kept before a rule refused what it holds was not read for
  it (#2241), and a rule may refuse more characters than it did when a document was kept (D-220).

  Each description and guidance that holds a character a person does not see
  (`Ehos.Text.hidden?/1`) is left out (nil). A capability, a process or a contract with a label
  that is not one (`Ehos.Text.label_refusal/1`) is left out whole: a label is required, and an
  enum's member is a value the assistant sends, so neither can be changed.
  """
  @spec served(map() | nil) :: map() | nil
  def served(nil), do: nil

  def served(%{} = document) do
    document
    |> section("capabilities", &labelled?(capability_labels(&1, [])))
    |> section("processes", &labelled?([{&1["label"], []}]))
    |> section("contracts", &labelled?([{&1["context_label"], []}]))
    |> unseen_texts()
  end

  defp section(document, key, keep?), do: map_section(document, key, &Enum.filter(&1, keep?))

  defp map_section(document, key, fun) do
    case document do
      %{^key => entries} when is_list(entries) -> %{document | key => fun.(entries)}
      _none -> document
    end
  end

  defp labelled?(named) do
    Enum.all?(named, fn {text, _path} ->
      not is_binary(text) or Text.label_refusal(text) == nil
    end)
  end

  defp unseen_texts(document) do
    Enum.reduce(@texts, document, fn {section, _named_by, keys}, served ->
      map_section(served, section, &Enum.map(&1, fn entry -> unseen_entry(entry, keys) end))
    end)
  end

  defp unseen_entry(entry, keys), do: Enum.reduce(keys, entry, &unseen/2)

  defp unseen(key, %{} = entry) do
    if hidden_text?(entry[key]), do: %{entry | key => nil}, else: entry
  end

  defp unseen(_key, entry), do: entry

  defp hidden_text?(text) when is_binary(text), do: Text.hidden?(text)
  defp hidden_text?(_none), do: false

  @doc """
  What EHOS keeps of `bytes`, an assistant document that came with the manifest whose canonical
  or authority form is `manifest`, or the reasons it is refused.
  """
  @spec read(binary(), map()) :: {:ok, kept()} | {:error, [String.t(), ...]}
  def read(bytes, _manifest) when byte_size(bytes) > @max_bytes,
    do:
      refuse([
        "the assistant document is #{byte_size(bytes)} bytes; at most #{@max_bytes} are accepted"
      ])

  def read(bytes, %{} = manifest) when is_binary(bytes) do
    with {:ok, decoded} <- decode(bytes),
         :ok <- storable(decoded),
         :ok <- GraphDocument.bounded(decoded),
         :ok <- counted(decoded),
         :ok <- no_reference(decoded),
         :ok <- guided(decoded),
         :ok <- validate(decoded),
         :ok <- offered(decoded["capabilities"], Applications.capabilities(manifest)),
         :ok <- featured(decoded["capabilities"]),
         :ok <- labels(decoded),
         :ok <- texts(decoded) do
      {:ok, %{document: decoded, digest: decoded |> Jcs.encode() |> Manifest.digest()}}
    else
      {:error, reasons} -> refuse(reasons)
    end
  end

  defp decode(bytes) do
    case Jason.decode(bytes) do
      {:ok, %{} = decoded} ->
        {:ok, decoded}

      {:ok, _other} ->
        {:error, ["the assistant document must be a JSON object"]}

      # Jason names the position and the byte it stopped at, never a long token.
      {:error, error} ->
        {:error, ["the assistant document is not JSON: #{Exception.message(error)}"]}
    end
  end

  # D-49: a reason quotes the document's own values, and a NUL would end the record of the refusal.
  defp storable(decoded) do
    if Text.all_storable?(decoded),
      do: :ok,
      else:
        {:error,
         ["the assistant document holds a NUL character (\\u0000), which EHOS cannot store"]}
  end

  # Before the schema reads it, so its work is bounded by these too; read whatever the shape, which
  # the schema refuses after.
  defp counted(%{"capabilities" => capabilities}) when is_list(capabilities) do
    if length(capabilities) > @max_capabilities do
      {:error,
       [
         "/capabilities lists #{length(capabilities)} capabilities; at most " <>
           "#{@max_capabilities} are accepted"
       ]}
    else
      capabilities
      |> Enum.with_index()
      |> Enum.find_value(:ok, fn {capability, index} -> fields(capability, index) end)
    end
  end

  defp counted(_decoded), do: :ok

  defp fields(%{} = capability, index) do
    schemas = for key <- ["input", "output"], is_map(capability[key]), do: capability[key]
    {count, deepest} = Enum.reduce(schemas, {0, 0}, &walk(top_fields(&1), 1, &2))

    cond do
      count > @max_fields ->
        {:error,
         [
           "/capabilities/#{index} holds #{count} fields in its input and output; at most " <>
             "#{@max_fields} are accepted"
         ]}

      deepest > @max_nesting ->
        {:error,
         [
           "/capabilities/#{index} nests a field's schema #{deepest} levels deep; at most " <>
             "#{@max_nesting} are accepted"
         ]}

      true ->
        nil
    end
  end

  defp fields(_capability, _index), do: nil

  defp top_fields(%{"properties" => %{} = properties}), do: Map.values(properties)
  defp top_fields(_schema), do: []

  # Each field counts once, and its depth is its own level: a field of the input is at 1.
  defp walk(schemas, depth, acc) do
    Enum.reduce(schemas, acc, fn
      %{} = schema, {count, deepest} ->
        walk(inner(schema), depth + 1, {count + 1, max(deepest, depth)})

      _other, acc ->
        acc
    end)
  end

  defp inner(schema) do
    top_fields(schema) ++
      List.wrap(if is_map(schema["items"]), do: schema["items"]) ++
      if(is_list(schema["anyOf"]), do: schema["anyOf"], else: [])
  end

  # D-214: nothing in the document reaches outside it.
  defp no_reference(decoded) do
    case references([{decoded, []}], []) do
      [] -> :ok
      reasons -> {:error, Enum.reverse(reasons)}
    end
  end

  defp references([], found), do: found

  defp references(_left, found) when length(found) >= @max_reasons, do: found

  defp references([{%{} = map, path} | rest], found) do
    found =
      for key <- ["$ref", "$id"], is_map_key(map, key), reduce: found do
        found ->
          [
            "#{pointer(Enum.reverse([key | path]))}: #{key} is refused; nothing in an " <>
              "assistant document refers outside it"
            | found
          ]
      end

    references(Enum.map(map, fn {key, value} -> {value, [key | path]} end) ++ rest, found)
  end

  defp references([{list, path} | rest], found) when is_list(list),
    do:
      references(
        Enum.with_index(list, fn value, index -> {value, [index | path]} end) ++ rest,
        found
      )

  defp references([_scalar | rest], found), do: references(rest, found)

  defp guided(%{"capabilities" => capabilities}) when is_list(capabilities) do
    reasons =
      for {%{"guidance" => guidance}, index} <- Enum.with_index(capabilities),
          is_binary(guidance),
          String.length(guidance) > @max_guidance,
          do:
            "/capabilities/#{index}/guidance: is #{String.length(guidance)} characters; an " <>
              "assistant is given at most #{@max_guidance}"

    if reasons == [], do: :ok, else: {:error, reasons}
  end

  defp guided(_decoded), do: :ok

  defp validate(decoded) do
    case Schema.validate(decoded, @root, @schema, %{}, most: @max_reasons) do
      {:ok, _valid} ->
        :ok

      # A refusal gives at least one reason, whatever JSV says or leaves out.
      {:error, []} ->
        {:error, ["the document is not an ehos.assistant/v1 document"]}

      {:error, reasons} ->
        {:error, for(reason <- reasons, do: "#{pointer(reason.path)}: #{reason.message}")}
    end
  end

  # D-214: an assistant sees only what the manifest offers a person, as the same kind.
  defp offered(capabilities, offers) do
    {reasons, _seen} =
      capabilities
      |> Enum.with_index()
      |> Enum.reduce({[], MapSet.new()}, fn {capability, index}, {reasons, seen} ->
        name = capability["capability"]
        kind = @kinds[capability["kind"]]

        reason =
          cond do
            MapSet.member?(seen, name) ->
              "names #{name} twice; a capability is opened once"

            not is_map_key(offers, name) ->
              "#{name} is not a capability the manifest offers"

            offers[name].kind != kind ->
              "#{name} is a #{offers[name].kind} in the manifest, and the document opens a " <>
                "#{kind}"

            true ->
              nil
          end

        reasons = if reason, do: ["/capabilities/#{index}: #{reason}" | reasons], else: reasons
        {reasons, MapSet.put(seen, name)}
      end)

    case reasons do
      [] -> :ok
      reasons -> {:error, Enum.reverse(reasons)}
    end
  end

  defp featured(capabilities) do
    case Enum.count(capabilities, &(&1["exposure"] == "featured")) do
      count when count > @max_featured ->
        {:error,
         [
           "/capabilities features #{count} capabilities; at most #{@max_featured} are offered " <>
             "as tools of their own"
         ]}

      _count ->
        :ok
    end
  end

  # What a person or an assistant reads as a name: the capabilities' and processes' labels, the
  # contexts' labels, and each field's title and enum's members, at any depth.
  defp labels(decoded) do
    named =
      Enum.concat([
        for(
          {capability, index} <- Enum.with_index(decoded["capabilities"]),
          do: {capability["label"], ["capabilities", index, "label"]}
        ),
        for(
          {process, index} <- Enum.with_index(decoded["processes"]),
          do: {process["label"], ["processes", index, "label"]}
        ),
        for(
          {contract, index} <- Enum.with_index(decoded["contracts"]),
          do: {contract["context_label"], ["contracts", index, "context_label"]}
        ),
        for(
          {capability, index} <- Enum.with_index(decoded["capabilities"]),
          named <- field_labels(capability, ["capabilities", index]),
          do: named
        )
      ])

    # Only as many reasons as a refusal gives are made: a document of short labels that are not
    # labels, such as line breaks, holds hundreds of thousands.
    reasons =
      named
      |> Stream.filter(fn {text, _path} -> is_binary(text) end)
      |> Stream.map(fn {text, path} -> {Text.label_refusal(text), path} end)
      |> Stream.reject(fn {refusal, _path} -> is_nil(refusal) end)
      |> Enum.take(@max_reasons)

    case for {refusal, path} <- reasons, do: "#{pointer(path)}: #{refusal}" do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp texts(decoded) do
    texts =
      Enum.flat_map(@texts, fn {section, named_by, keys} ->
        text_places(decoded[section], section, named_by, keys)
      end)

    reasons =
      for {text, path, key, name} <- texts,
          is_binary(text),
          Text.hidden?(text),
          do:
            "#{pointer(path)}: holds a character a person does not see, such as a control, " <>
              "format, line separator or paragraph separator character other than a line " <>
              "feed or a tab; in the #{key} of #{name}"

    case Enum.take(reasons, @max_reasons) do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp text_places(entries, section, named_by, keys) do
    for {entry, index} <- Enum.with_index(entries),
        key <- keys,
        do: {entry[key], [section, index, key], key, entry[named_by]}
  end

  # A capability's label, and the labels of its input and output, each with its path under `path`.
  defp capability_labels(capability, path),
    do: [{capability["label"], path ++ ["label"]} | field_labels(capability, path)]

  # The labels of a capability's input and output: titles and enums' members.
  defp field_labels(capability, path) do
    for key <- ["input", "output"],
        is_map_key(capability, key),
        named <- schema_labels(capability[key], path ++ [key]),
        do: named
  end

  # The schema has validated the shape, so each place holds what it should.
  defp schema_labels(schema, path),
    do:
      own_labels(schema, path) ++ contract_type_labels(schema, path) ++ inner_labels(schema, path)

  defp own_labels(schema, path) do
    title = if is_binary(schema["title"]), do: [{schema["title"], path ++ ["title"]}], else: []

    title ++
      for {member, index} <- Enum.with_index(schema["enum"] || []),
          do: {member, path ++ ["enum", index]}
  end

  defp contract_type_labels(%{"x-ehos-contract-type" => type}, path),
    do: contract_type_members(type, path ++ ["x-ehos-contract-type"])

  defp contract_type_labels(_schema, _path), do: []

  # An enum's members, also of a list's, at any depth.
  defp contract_type_members(%{"enum" => members}, path) do
    for {member, index} <- Enum.with_index(members), do: {member, path ++ ["enum", index]}
  end

  defp contract_type_members(%{"list" => inner}, path),
    do: contract_type_members(inner, path ++ ["list"])

  defp contract_type_members(_type, _path), do: []

  defp inner_labels(schema, path) do
    Enum.concat([
      for(
        {name, field} <- schema["properties"] || %{},
        named <- schema_labels(field, path ++ ["properties", name]),
        do: named
      ),
      if(is_map(schema["items"]),
        do: schema_labels(schema["items"], path ++ ["items"]),
        else: []
      ),
      for(
        {branch, index} <- Enum.with_index(schema["anyOf"] || []),
        named <- schema_labels(branch, path ++ ["anyOf", index]),
        do: named
      )
    ])
  end

  # A path as a JSON pointer, `~` and `/` in a key escaped, and a key of anything but plain
  # characters quoted, so it cannot carry a line break into a reason.
  defp pointer([]), do: "the document"

  defp pointer(segments) do
    Enum.map_join(segments, fn
      index when is_integer(index) -> "/#{index}"
      key -> "/" <> segment(key)
    end)
  end

  defp segment(key) do
    escaped = key |> String.replace("~", "~0") |> String.replace("/", "~1")
    if escaped =~ ~r/\A[A-Za-z0-9_.:~$-]+\z/, do: escaped, else: inspect(escaped)
  end

  defp refuse(reasons) do
    {:error,
     reasons
     |> Enum.take(@max_reasons)
     |> Enum.map(&Text.cut("assistant document: " <> &1, @max_reason_length))}
  end
end

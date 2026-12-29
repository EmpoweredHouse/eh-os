defmodule Ehos.EiExport.Document do
  @moduledoc """
  Reads one export document, `ehos.ei_export/v1`, as EHOS takes it with a deployment: what of the
  application's read models leaves for the `ei` role, and how (D-EI).

  The application wrote it, so nothing in it is trusted. `read/2` takes its bytes and the name of
  the application the manifest it came with deploys, and in this order:

  1. refuses more than `max_bytes/0`, then decodes it;
  2. refuses a NUL anywhere, which EHOS cannot store, before any reason quotes the document;
  3. bounds it as D-123 bounds a graph document (`Ehos.Landscape.Document.bounded/1`);
  4. leaves out, for what follows, each field whose `exit` is text EHOS does not know: it does not
     leave, and the view names it in `dropped` (`entries/1`);
  5. validates it against the schema, `priv/schemas/ehos.ei_export/v1.json`, copied unchanged
     from ehos_contract;
  6. refuses an `application` other than the manifest's, and a document of which no view leaves:
     an application whose contracts mark no read model for EI brings none. So a kept document means
     that a view leaves, which is what lets the description of the business leave;
  7. refuses an entity that names a subject and is no person, or is a person and names none; a
     field whose schema `Ehos.EiExport.FieldSchema` refuses, read with the document's entities and
     its lists of identifiers; and a field of a view by a name another field of the view has, whether
     either leaves or not;
  8. refuses an exportable view whose `key` names a field it does not list, or one that is not one
     leaf, as an array or an object of one value is not;
  9. refuses an exportable document view whose `title` is not an exported, plain field of one
     leaf, not an array or an object, that is not personal, and two such views keyed by one
     entity, so that a reference is given one title at most, and only of a view that leaves;
  10. refuses a label, a title or a context's name that is not a label as
      `Ehos.Text.label_refusal/1` reads one (D-75, D-220);
  11. names what it keeps by the digest of its canonical form (JCS). It keeps the document as
      given, `format` included, which EHOS compares and never computes.

  A refusal gives at least one reason and at most `max_reasons/0`, each at most
  `max_reason_length/0` characters, at the place of the value it is about.
  """

  alias Ehos.Applications.EhosYaml.Schema
  alias Ehos.Applications.Manifest
  alias Ehos.EiExport.FieldSchema
  alias Ehos.Landscape.Document, as: GraphDocument
  alias Ehos.Text

  @source Path.expand("../../../priv/schemas/ehos.ei_export/v1.json", __DIR__)
  @external_resource @source
  # Built without its `$id`, so JSV names each place by a pointer of the schema itself; the file
  # stays as ehos_contract released it.
  @schema @source |> File.read!() |> Jason.decode!() |> Map.delete("$id")
  @root Schema.build!(@schema)

  @max_bytes 1_048_576
  @max_reasons 50
  @max_reason_length 256
  @exits ~w(plain pseudonym)
  # The schema's `name`: what the role may name as a field left out.
  @field_name ~r/\A[a-z][a-z0-9_]{0,254}\z/

  @typedoc "What is kept of a document: the document as given and decoded, and its digest."
  @type kept :: %{document: map(), digest: String.t()}

  @typedoc """
  A view of a kept document as the role is given it: the view's object with the fields EHOS does
  not read left out, and the names of those, in the document's order.
  """
  @type entry :: %{entry: map(), dropped: [String.t()]}

  @doc """
  The versions of the format EHOS reads, as interfaces are named (D-91): the one the schema it
  holds documents to names.

      iex> Ehos.EiExport.Document.versions()
      ["ehos.ei_export/v1"]
  """
  @spec versions() :: [String.t()]
  def versions, do: [@schema["properties"]["schema"]["const"]]

  @doc "At most this many bytes are read of a document."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "A refusal gives at most this many reasons."
  @spec max_reasons() :: pos_integer()
  def max_reasons, do: @max_reasons

  @doc "Each reason of a refusal is at most this many characters."
  @spec max_reason_length() :: pos_integer()
  def max_reason_length, do: @max_reason_length

  @doc """
  What EHOS keeps of `bytes`, an export document that came with a manifest of the application
  named `application`, or the reasons it is refused.
  """
  @spec read(binary(), String.t()) :: {:ok, kept()} | {:error, [String.t(), ...]}
  def read(bytes, _application) when byte_size(bytes) > @max_bytes,
    do:
      refuse([
        "the export document is #{byte_size(bytes)} bytes; at most #{@max_bytes} are accepted"
      ])

  def read(bytes, application) when is_binary(bytes) and is_binary(application) do
    with {:ok, decoded} <- decode(bytes),
         :ok <- storable(decoded),
         :ok <- GraphDocument.bounded(decoded),
         read = pruned(decoded),
         :ok <- validate(read),
         :ok <- same_application(read, application),
         :ok <- exports(read),
         :ok <- placed(people(read)),
         :ok <- placed(fields(read)),
         :ok <- placed(repeated_names(decoded)),
         :ok <- placed(keys(read)),
         :ok <- placed(titles(read)),
         :ok <- placed(labels(read)) do
      {:ok, %{document: decoded, digest: decoded |> Jcs.encode() |> Manifest.digest()}}
    else
      {:error, reasons} -> refuse(reasons)
    end
  end

  @doc """
  Each view of `document`, a document `read/2` kept, as the role is given it, in the document's
  order (`t:entry/0`).
  """
  @spec entries(map()) :: [entry()]
  def entries(%{"views" => views}) do
    for view <- views do
      {read, dropped} = Enum.split_with(view["fields"], &(&1["exit"] in @exits))
      %{entry: %{view | "fields" => read}, dropped: Enum.map(dropped, & &1["name"])}
    end
  end

  @doc """
  The view of `document`, a document `read/2` kept, whose table is `name`, as the role is given it,
  when it is exportable; `:error` for one the document does not name, or does not export.
  """
  @spec entry(map(), String.t()) :: {:ok, entry()} | :error
  def entry(document, name) when is_binary(name) do
    case Enum.find(entries(document), &(&1.entry["name"] == name)) do
      %{entry: %{"exportable" => true}} = entry -> {:ok, entry}
      _none -> :error
    end
  end

  @doc "How many views of `document`, a document `read/2` kept, leave."
  @spec exported_views(map()) :: non_neg_integer()
  def exported_views(%{"views" => views}), do: Enum.count(views, & &1["exportable"])

  defp decode(bytes) do
    case Jason.decode(bytes) do
      {:ok, %{} = decoded} ->
        {:ok, decoded}

      {:ok, _other} ->
        {:error, ["the export document must be a JSON object"]}

      # Jason names the position and the byte it stopped at, never a long token.
      {:error, error} ->
        {:error, ["the export document is not JSON: #{Exception.message(error)}"]}
    end
  end

  # D-49: a reason quotes the document's own values, and a NUL would end the record of the refusal.
  defp storable(decoded) do
    if Text.all_storable?(decoded),
      do: :ok,
      else:
        {:error, ["the export document holds a NUL character (\\u0000), which EHOS cannot store"]}
  end

  # A field whose exit a later version of the format gives, which EHOS does not know: it does not
  # leave, so neither the schema nor EHOS's checks read it, but the role names it as left out, so it
  # has a name as the schema's `name` is. Read whatever the shape, which the schema refuses after.
  defp pruned(%{"views" => views} = decoded) when is_list(views),
    do: %{decoded | "views" => Enum.map(views, &pruned_view/1)}

  defp pruned(decoded), do: decoded

  defp pruned_view(%{"fields" => fields} = view) when is_list(fields),
    do: %{view | "fields" => Enum.reject(fields, &unknown_exit?/1)}

  defp pruned_view(view), do: view

  defp unknown_exit?(%{"exit" => exit, "name" => name}) when is_binary(exit) and is_binary(name),
    do: exit not in @exits and name =~ @field_name

  defp unknown_exit?(_field), do: false

  defp validate(decoded) do
    case Schema.validate(decoded, @root, @schema, %{}, most: @max_reasons) do
      {:ok, _valid} ->
        :ok

      # A refusal gives at least one reason, whatever JSV says or leaves out.
      {:error, []} ->
        {:error, ["the document is not an ehos.ei_export/v1 document"]}

      {:error, reasons} ->
        {:error, for(reason <- reasons, do: "#{pointer(reason.path)}: #{reason.message}")}
    end
  end

  defp same_application(%{"application" => application}, application), do: :ok

  defp same_application(%{"application" => given}, application),
    do:
      {:error,
       [
         "/application: is #{given}, and the manifest deploys #{application}; a document " <>
           "describes the application it comes with"
       ]}

  defp exports(document) do
    if exported_views(document) > 0,
      do: :ok,
      else:
        placed([
          {["views"],
           "no view of the document leaves; an application that exports nothing brings no " <>
             "export document"}
        ])
  end

  defp placed([]), do: :ok

  defp placed(reasons) do
    {:error,
     reasons
     |> Enum.take(@max_reasons)
     |> Enum.map(fn {path, reason} -> "#{pointer(path)}: #{reason}" end)}
  end

  # An entity is a person exactly when it names the subject of its identity: one that says otherwise
  # would let a reference to a person leave as it is.
  defp people(document) do
    for {entity, e} <- Enum.with_index(document["entities"]),
        reason = person_reason(entity),
        do: {["entities", e, "person"], reason}
  end

  defp person_reason(%{"person" => false, "subject" => subject}) when is_binary(subject),
    do: "is false, and the entity names the subject #{subject}, which only a person has"

  defp person_reason(%{"person" => true, "subject" => nil}),
    do: "is true, and the entity names no subject, which a person has"

  defp person_reason(_entity), do: nil

  defp fields(document) do
    referents = referents(document)

    document
    |> each_field()
    |> Stream.flat_map(fn {view, field, path} ->
      FieldSchema.reasons(field, referents.({view["name"], field["name"]}), path, @max_reasons)
    end)
    |> Enum.take(@max_reasons)
  end

  # What the leaves of a field, by its view's name and its own, can refer to
  # (`t:Ehos.EiExport.FieldSchema.referents/0`), with each list of the document read once.
  defp referents(document) do
    people = Enum.filter(document["entities"], & &1["person"])
    plain = Enum.filter(document["untyped_ids"], &(&1["exit"] == "plain"))
    entities = MapSet.new(document["entities"], & &1["name"])
    persons = MapSet.new(people, & &1["name"])
    units = by_field(document["unit_ids"], &{&1["path"], &1["refers_to"]})
    untyped = by_field(plain, & &1["path"])

    fn field ->
      %{
        entities: entities,
        persons: persons,
        units: Map.get(units, field, MapSet.new()),
        untyped: Map.get(untyped, field, MapSet.new())
      }
    end
  end

  # What `value` gives of each of `listed`, by the view and the field it is about, read once.
  defp by_field(listed, value) do
    listed
    |> Enum.group_by(&{&1["view"], &1["field"]}, value)
    |> Map.new(fn {field, values} -> {field, MapSet.new(values)} end)
  end

  # A row, and the names the role leaves out of it, name each field by its name, so one view's
  # fields have a name each, the fields that do not leave with the others. The schema checked
  # every field's name that is left, and `pruned/1` the others'.
  defp repeated_names(document) do
    for {view, v} <- Enum.with_index(document["views"]),
        {name, f} <- repeated(view["fields"]),
        do: {["views", v, "fields", f, "name"], "is #{name}, which another field of the view is"}
  end

  # The names that an earlier one of `fields` has, each with its place. The schema does not read
  # the fields that do not leave, so there can be thousands: each name is looked up once.
  defp repeated(fields) do
    {repeated, _seen} =
      fields
      |> Enum.with_index()
      |> Enum.flat_map_reduce(MapSet.new(), fn {%{"name" => name}, f}, seen ->
        {if(name in seen, do: [{name, f}], else: []), MapSet.put(seen, name)}
      end)

    repeated
  end

  defp each_field(document) do
    for {view, v} <- Enum.with_index(document["views"]),
        {field, f} <- Enum.with_index(view["fields"]),
        do: {view, field, ["views", v, "fields", f]}
  end

  # A row's key repeats its values, so each part of it is a field that leaves, as one value. A view
  # that does not leave lists no fields, and gives no rows. The schema bounds no key's length, so the
  # fields are put by name once for a view, not once for each name.
  defp keys(document) do
    for {%{"exportable" => true} = view, v} <- Enum.with_index(document["views"]),
        fields = fields_by_name(view),
        {name, k} <- Enum.with_index(view["key"]),
        reason = key_reason(fields[name], name),
        do: {["views", v, "key", k], reason}
  end

  defp key_reason(nil, name), do: "names #{name}, which is not a field of the view that leaves"

  defp key_reason(field, name) do
    if FieldSchema.single?(field["schema"]),
      do: nil,
      else: "names #{name}, a field of more than one value; a key's part is one"
  end

  defp fields_by_name(view), do: Map.new(view["fields"], &{&1["name"], &1})

  # The title is what leaves for a reference to the view's rows, in place of their key: a plain
  # value of one leaf that the document does not mark personal, and one view's at most for each
  # entity. A view that does not leave lists no fields, so its title stands for nothing.
  defp titles(document) do
    documents =
      for {%{"document" => true, "exportable" => true} = view, v} <-
            Enum.with_index(document["views"]),
          do: {view, v}

    Enum.flat_map(documents, fn {view, v} -> title_reasons(view, ["views", v, "title"]) end) ++
      keyed_twice(documents)
  end

  defp title_reasons(%{"title" => nil}, _path), do: []

  defp title_reasons(%{"title" => title} = view, path) do
    field = fields_by_name(view)[title]

    cond do
      field == nil ->
        [{path, "names #{title}, which is not a field of the view that leaves"}]

      field["exit"] != "plain" ->
        [{path, "names #{title}, a field that leaves as a pseudonym; a title leaves as it is"}]

      field["personal_allowed"] ->
        [{path, "names #{title}, a personal field; a title is not personal"}]

      not FieldSchema.single?(field["schema"]) ->
        [{path, "names #{title}, a field of more than one value; a title is one"}]

      true ->
        []
    end
  end

  # A reference to an entity is given one view's title at most.
  defp keyed_twice(documents) do
    for({view, v} <- documents, entity = keyed_by(view), entity != nil, do: {entity, v})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {entity, [_first | rest]} ->
      for v <- rest,
          do: {["views", v, "key"], "is keyed by #{entity}, as another document view is"}
    end)
    |> Enum.sort()
  end

  # The entity a view's rows are, when its key is one field whose one leaf refers to it.
  defp keyed_by(%{"key" => [name]} = view) do
    case fields_by_name(view)[name] do
      %{"schema" => schema} -> FieldSchema.refers_to(schema)
      nil -> nil
    end
  end

  defp keyed_by(_view), do: nil

  # What a person reads as a name: entities', views' and fields' labels, titles, context names.
  defp labels(document) do
    named =
      Enum.concat([
        for(
          {entity, e} <- Enum.with_index(document["entities"]),
          do: {entity["label"], ["entities", e, "label"]}
        ),
        for(
          {view, v} <- Enum.with_index(document["views"]),
          key <- ["label", "title", "context"],
          do: {view[key], ["views", v, key]}
        ),
        for(
          {_view, field, path} <- each_field(document),
          do: {field["label"], path ++ ["label"]}
        )
      ])

    named
    |> Stream.filter(fn {text, _path} -> is_binary(text) end)
    |> Stream.map(fn {text, path} -> {path, Text.label_refusal(text)} end)
    |> Stream.reject(fn {_path, refusal} -> is_nil(refusal) end)
    |> Enum.take(@max_reasons)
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
     |> Enum.map(&Text.cut("export document: " <> &1, @max_reason_length))}
  end
end

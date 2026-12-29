defmodule Ehos.EiExport.FieldSchema do
  @moduledoc """
  Checks the schema of one field of an export document against EHOS's own meta-schema for it,
  `priv/schemas/ehos.ei_export/field.json` (D-EI), and against what makes "no marker means plain"
  safe, which the meta-schema cannot state.

  An identifier leaves as a pseudonym only where a leaf of the field's schema carries
  `x-ehos-pseudonym`; anywhere else it would leave as it is. So the schema must leave no place a
  marker does not reach: it uses only the keywords the meta-schema lists, an object names its
  properties and closes them with `additionalProperties: false`, an array names its items, and a
  leaf is a scalar that carries `x-ehos-contract-type`. A marker sits only on a string or integer
  leaf; a leaf that refers to an entity that is a person carries one; and the field's `exit` is
  `pseudonym` exactly when a leaf carries one. `x-ehos-contract-unit`, what a number counts, sits
  only on a leaf, and `x-ehos-contract-text`, the contract's mark of text a person writes, only on
  a string leaf that carries no marker.

  A leaf without a marker also says what it lets out, so that no identifier leaves as it is because
  the document forgot it: what it refers to is an entity of the document or a unit that the document
  lists, and an identifier that refers to nothing is one that the document lists as leaving as it is.
  """

  alias Ehos.Applications.EhosYaml.Schema

  @source Path.expand("../../../priv/schemas/ehos.ei_export/field.json", __DIR__)
  @external_resource @source
  @schema @source |> File.read!() |> Jason.decode!()
  @root Schema.build!(@schema)

  @containers ~w(array object)
  @markable ~w(string integer)
  @container_keywords ~w(items properties required additionalProperties)
  # The contract types that say a day or an instant, with the format each is written in.
  @dates %{"date" => "date", "timestamp" => "date-time"}

  @typedoc """
  What the document says a field's leaves can refer to: the names of its entities, and of those that
  are people; and of this field, by the names of the members on the way to the leaf, the units its
  leaves refer to, and the identifiers that refer to nothing and leave as they are.
  """
  @type referents :: %{
          entities: MapSet.t(String.t()),
          persons: MapSet.t(String.t()),
          units: MapSet.t({[String.t()], String.t()}),
          untyped: MapSet.t([String.t()])
        }

  @doc """
  The reasons the schema of `field`, a field of an export document, is refused, each with the
  place of the value it is about under `path`, at most `most`; none when it is accepted.
  `referents` is what the document says its leaves can refer to.
  """
  @spec reasons(map(), referents(), [String.t() | non_neg_integer()], pos_integer()) ::
          [{[String.t() | non_neg_integer()], String.t()}]
  def reasons(%{"schema" => schema} = field, referents, path, most) do
    case Schema.validate(schema, @root, @schema, %{}, most: most) do
      {:ok, _valid} ->
        schema
        |> nodes(path ++ ["schema"])
        |> Enum.flat_map(&node_reasons(&1, referents, length(path) + 1))
        |> Kernel.++(exit_reasons(field, schema, path))
        |> Enum.take(most)

      {:error, []} ->
        [{path ++ ["schema"], "is not a schema EHOS reads for an exported field"}]

      {:error, reasons} ->
        for reason <- reasons, do: {path ++ ["schema" | reason.path], reason.message}
    end
  end

  @doc """
  Whether a leaf of `schema`, a field's schema the meta-schema accepted, carries `x-ehos-pseudonym`.
  """
  @spec marked?(map()) :: boolean()
  def marked?(schema), do: schema |> nodes([]) |> Enum.any?(fn {node, _} -> marker?(node) end)

  @doc """
  Whether `schema`, a field's schema the meta-schema accepted, is one value: neither an array nor an
  object, even of one leaf.
  """
  @spec single?(map()) :: boolean()
  def single?(schema), do: leaf?(schema)

  @doc """
  Whether `schema`, a field's schema the meta-schema accepted, is one day or one instant: a string
  leaf of the contract type `date` or `timestamp` in that type's `format`, whose value a document
  shows as it is, so no enum, which it shows by a label, and no reference, by a title.
  """
  @spec date?(map()) :: boolean()
  def date?(%{"x-ehos-contract-type" => type, "format" => format} = schema) do
    @dates[type] == format and base_type(schema) == "string" and
      not is_map_key(schema, "enum") and refers_to(schema) == nil
  end

  def date?(_schema), do: false

  @doc """
  The entity the one leaf of `schema` refers to, when `schema` is a single leaf that refers to one;
  nil otherwise.
  """
  @spec refers_to(map()) :: String.t() | nil
  def refers_to(schema) do
    if leaf?(schema), do: schema["x-ehos-contract-refers-to"], else: nil
  end

  @doc """
  The entities the leaves of `schema`, a field's schema the meta-schema accepted, refer to and
  leave as they are, without `x-ehos-pseudonym`, at any depth, each once: those whose title a
  document can show in place of the id.
  """
  @spec shown_references(map()) :: [String.t()]
  def shown_references(schema) do
    for {node, _path} <- nodes(schema, []),
        not marker?(node),
        entity = node["x-ehos-contract-refers-to"],
        is_binary(entity),
        uniq: true,
        do: entity
  end

  # Every node of the schema with its place, the schema itself first.
  defp nodes(schema, path) do
    inner =
      Enum.concat(
        for(
          {name, property} <- Map.get(schema, "properties", %{}),
          node <- nodes(property, path ++ ["properties", name]),
          do: node
        ),
        if(is_map(schema["items"]), do: nodes(schema["items"], path ++ ["items"]), else: [])
      )

    [{schema, path} | inner]
  end

  # `base` is how many segments of the node's place come before the schema's own.
  defp node_reasons({node, path}, referents, base) do
    case base_type(node) do
      "object" -> object_reasons(node, path)
      "array" -> array_reasons(node, path)
      type -> leaf_reasons(node, type, path) ++ referent_reasons(node, path, referents, base)
    end
  end

  defp object_reasons(node, path) do
    Enum.concat([
      if(names_properties?(node),
        do: [],
        else: [{path, "is an object that names no properties; each place of a value is named"}]
      ),
      if(node["additionalProperties"] == false,
        do: [],
        else: [{path, "is an object without additionalProperties: false; it must be closed"}]
      ),
      if(is_map_key(node, "items"), do: [{path ++ ["items"], "belongs to an array"}], else: []),
      on_container(node, path)
    ])
  end

  defp names_properties?(node), do: Map.get(node, "properties", %{}) != %{}

  defp array_reasons(node, path) do
    Enum.concat([
      if(is_map_key(node, "items"),
        do: [],
        else: [{path, "is an array without items; each place of a value is named"}]
      ),
      for(
        keyword <- ["properties", "required", "additionalProperties"],
        is_map_key(node, keyword),
        do: {path ++ [keyword], "belongs to an object"}
      ),
      on_container(node, path)
    ])
  end

  # A marker or a contract type describes a value, which a container is not.
  defp on_container(node, path) do
    for keyword <- [
          "x-ehos-pseudonym",
          "x-ehos-contract-type",
          "x-ehos-contract-unit",
          "x-ehos-contract-refers-to",
          "x-ehos-contract-text"
        ],
        is_map_key(node, keyword),
        do: {path ++ [keyword], "sits on a #{base_type(node)}; only a leaf carries it"}
  end

  defp leaf_reasons(node, type, path) do
    Enum.concat([
      for(
        keyword <- @container_keywords,
        is_map_key(node, keyword),
        do: {path ++ [keyword], "belongs to an array or an object, and this is a #{type}"}
      ),
      if(is_map_key(node, "x-ehos-contract-type"),
        do: [],
        else: [{path, "is a leaf without x-ehos-contract-type"}]
      ),
      if(marker?(node) and type not in @markable,
        do: [{path ++ ["x-ehos-pseudonym"], "sits on a #{type}; only a string or an integer is"}],
        else: []
      ),
      text_reasons(node, type, path)
    ])
  end

  # Text a person writes leaves as it is, so it is a string that no pseudonym covers.
  defp text_reasons(%{"x-ehos-contract-text" => true} = node, type, path) do
    cond do
      type != "string" ->
        [{path ++ ["x-ehos-contract-text"], "sits on a #{type}; only a string is free text"}]

      marker?(node) ->
        [
          {path ++ ["x-ehos-contract-text"],
           "sits on a leaf that leaves as a pseudonym; free text leaves as it is"}
        ]

      true ->
        []
    end
  end

  defp text_reasons(_node, _type, _path), do: []
  # A marked leaf leaves as a pseudonym, whatever it refers to.
  defp referent_reasons(%{"x-ehos-pseudonym" => _marker}, _path, _referents, _base), do: []

  defp referent_reasons(%{"x-ehos-contract-refers-to" => name}, path, referents, base) do
    cond do
      MapSet.member?(referents.persons, name) ->
        [{path, "refers to #{name}, a person, and carries no x-ehos-pseudonym"}]

      MapSet.member?(referents.entities, name) or
          MapSet.member?(referents.units, {members(path, base), name}) ->
        []

      true ->
        [
          {path,
           "refers to #{name}, which is no entity of the document and no unit its unit_ids " <>
             "lists there, and carries no x-ehos-pseudonym"}
        ]
    end
  end

  defp referent_reasons(%{"x-ehos-contract-type" => "id"}, path, referents, base) do
    if MapSet.member?(referents.untyped, members(path, base)),
      do: [],
      else: [
        {path,
         "is an identifier that refers to nothing and carries no x-ehos-pseudonym, and " <>
           "untyped_ids does not list it as leaving plain"}
      ]
  end

  defp referent_reasons(_node, _path, _referents, _base), do: []

  # The names of the members on the way to a node, as the document's lists of identifiers give them:
  # a list on the way has no name.
  defp members(path, base), do: path |> Enum.drop(base) |> named()

  defp named(["properties", name | rest]), do: [name | named(rest)]
  defp named(["items" | rest]), do: named(rest)
  defp named([]), do: []

  defp exit_reasons(%{"exit" => "pseudonym"}, schema, path) do
    if marked?(schema),
      do: [],
      else: [
        {path ++ ["exit"], "is pseudonym, and no leaf of the schema carries x-ehos-pseudonym"}
      ]
  end

  defp exit_reasons(%{"exit" => exit}, schema, path) do
    if marked?(schema),
      do: [{path ++ ["exit"], "is #{exit}, and a leaf of the schema carries x-ehos-pseudonym"}],
      else: []
  end

  defp leaf?(node), do: base_type(node) not in @containers

  defp marker?(node), do: is_map_key(node, "x-ehos-pseudonym")

  defp base_type(%{"type" => [type, "null"]}), do: type
  defp base_type(%{"type" => type}), do: type
end

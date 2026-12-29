defmodule Ehos.Ei.DocumentPage do
  @moduledoc """
  What the `ei` role makes of a page of documents that an application's export query answered,
  for one read the governance plane allowed. A document is one row of a document view as a person
  reads it: its key, its title, its date, the view's label, and one attribute for each field that
  leaves, with the field's label, type and unit. The role checks the page against the view's entry in the export
  document, and puts a pseudonym in place of every marked leaf. A page that fails one check is
  withheld whole, so a recipient gets no part of it.

    * **The read.** The page has the view's format in force. A document view is read whole, so a
      page has no date and no removed keys.
    * **The document.** Each document is an object of `key`, `title`, `label` and `attributes`,
      and nothing else. Its `label` is the view's label. Its key has one part for each key field,
      valid against the field's schema, and is pseudonymised as a row's key is
      (`Ehos.Ei.ViewPage.key/4`). Each part is the value that the attribute of its field shows,
      where an enum's member is shown by its label.
    * **The attributes.** The attributes of the fields EHOS could not read (`dropped`) are
      deleted. The document then has one attribute for each field of the view, and none of a field
      the view does not export. Each has its field's label and type as the entry gives them.
    * **The values.** An attribute's value is valid against its field's schema as a person reads
      it: an enum's value is its member's label, and a reference that leaves as it is can be the
      title of the document it refers to, valid against that title field's schema. It can be a
      title only where the governance plane named a title for its entity (`titles`); elsewhere it
      is its id. A key field's value, and the title, show a reference as it is. A leaf marked
      `x-ehos-pseudonym` is valid against its own schema, and is replaced by its pseudonym
      whatever the application sent there (`Ehos.Ei.PageCheck`).
    * **The title.** The value of the view's title field, a field that leaves as it is and is not
      personal, valid against its schema as a person reads it. Where the view names no title
      field, or the value is null, the title is the document's key, its parts joined by `/`. A
      title the application sends for a view that names no title field is refused, and so is one
      that is not the value of its field's attribute. Where that field is a reference, its attribute
      can show another title, so the two are not compared.
    * **What the application does not send.** The role adds the document's date, the value of the
      view's date field in that document, and each attribute's unit, which the field's schema
      gives. It converts neither: a value leaves as the application holds it. The units come once
      for each document, and the application's page does not carry them, so a page whose units alone
      are more than the role answers (`Ehos.Ei.max_answer_bytes/0`) is refused before they are
      added.

  Where an id is itself free text, the role cannot tell a title from an id. There, only the
  application holds the rule that a reference shows the title of a document view that leaves.
  """

  alias Ehos.Ei.{PageCheck, ViewPage}

  @marker "x-ehos-pseudonym"
  @document ["attributes", "key", "label", "title"]
  @attribute ["field", "label", "type", "value"]
  @dates ["date", "timestamp"]

  @typedoc """
  What the numbers of a field count, as its schema says: nil for nothing, the unit of a value or
  of each value of a list, or for a value made of fields, the units of the members that have one.
  """
  @type unit :: String.t() | %{String.t() => unit()} | nil

  @typedoc "One attribute of the view's documents: its field, label, type and unit, and its check."
  @type attribute :: %{
          field: String.t(),
          label: String.t() | nil,
          type: String.t(),
          unit: unit(),
          root: JSV.Root.t()
        }

  @typedoc """
  A document view's entry, built once for a read (`entry/4`): the view's entry as a page of rows
  reads it, the view's label, its title field and that field's check, the name of its date field,
  its attributes, and the bytes of their units, which each document repeats.
  """
  @type entry :: %{
          rows: ViewPage.entry(),
          label: String.t() | nil,
          title: %{field: String.t(), root: JSV.Root.t()} | nil,
          date: String.t() | nil,
          attributes: [attribute()],
          units_bytes: non_neg_integer()
        }

  @typedoc "A page as the role answers it, before its `next` is sealed."
  @type t :: %{documents: [map()], next: String.t() | nil}

  @doc """
  The entry of a document view as the governance plane gave it, `view` an object of the export
  document, with `dropped`, the fields it pruned, `format`, the view's format in force, and
  `titles`, the schema of the title field of the document view each entity a reference of the view
  can show the title of. Or why the role cannot read with it: as `Ehos.Ei.ViewPage.entry/3`, a view
  that is not a document view, a title field that does not leave as it is or is personal, or a
  date field that does not leave as it is or is not one date or timestamp.
  """
  @spec entry(map(), [String.t()], String.t(), %{optional(String.t()) => map()}) ::
          {:ok, entry()} | {:error, String.t()}
  def entry(%{"document" => true} = view, dropped, format, titles) when is_map(titles) do
    with {:ok, rows} <- ViewPage.entry(view, dropped, format),
         {:ok, title} <- title_field(view),
         {:ok, date} <- date_field(view["date"], view["fields"]),
         {:ok, attributes} <- PageCheck.each(view["fields"], &attribute(&1, rows.key, titles)) do
      {:ok,
       %{
         rows: rows,
         label: view["label"],
         title: title,
         date: date,
         attributes: attributes,
         units_bytes: attributes |> Enum.map(& &1.unit) |> Jason.encode!() |> byte_size()
       }}
    end
  end

  def entry(_view, _dropped, _format, _titles), do: {:error, "the view is not a document view"}

  @doc """
  The page `answer`, the application's answer of status 200, for `read` of the document view of
  `entry`, checked and pseudonymised; or why it is withheld, as `Ehos.Ei.ViewPage.page/3` says, or
  `:answer_too_large` when its units alone are more than the role answers.
  """
  @spec page(entry(), ViewPage.read(), term()) ::
          {:ok, t()}
          | {:error, :format_changed | :answer_too_large | {:invalid_value, String.t()}}
  def page(entry, read, %{"format" => format, "documents" => documents, "next" => next})
      when is_binary(format) and is_list(documents) and (is_binary(next) or is_nil(next)) do
    with :ok <- in_force(format, entry.rows.format),
         :ok <- units_fit(entry, documents),
         {:ok, documents} <- checked(entry, read, documents) do
      {:ok, %{documents: documents, next: next}}
    end
  end

  def page(_entry, _read, _answer),
    do: invalid("the answer is not a page of documents with a format and a next")

  defp title_field(%{"title" => nil}), do: {:ok, nil}

  # D-EI: a title is shown wherever another document refers to this one, so it leaves as it is
  # and is no one's personal data. `Ehos.EiExport.Document` refuses a document that says
  # otherwise; the role does not read with one.
  defp title_field(%{"title" => name, "fields" => fields}) when is_binary(name),
    do: fields |> Enum.find(&(&1["name"] == name)) |> titled(name)

  defp title_field(_view), do: {:error, "the view's title is not the name of a field"}

  defp titled(%{"exit" => "plain", "personal_allowed" => false, "schema" => %{} = schema}, name) do
    with {:ok, root} <- PageCheck.root(name, shown(schema, %{})),
         do: {:ok, %{field: name, root: root}}
  end

  defp titled(_field, name),
    do: {:error, "the title names #{name}, which is not a plain field of no one's personal data"}

  # D-EI: a date may be personal, as only its own document shows it. `Ehos.EiExport.Document`
  # refuses a document whose date is not one plain date or timestamp; the role does not read with
  # one.
  defp date_field(nil, _fields), do: {:ok, nil}

  defp date_field(name, fields) do
    case Enum.find(fields, &(&1["name"] == name)) do
      %{"exit" => "plain", "schema" => %{"x-ehos-contract-type" => type}} when type in @dates ->
        {:ok, name}

      _field ->
        {:error, "the date names #{inspect(name)}, which is not a plain date or timestamp"}
    end
  end

  # A key field's value is the document's own, so a reference in it shows no title.
  defp attribute(%{"name" => name, "schema" => %{} = schema} = field, key, titles) do
    titles = if name in key, do: %{}, else: titles

    with {:ok, root} <- PageCheck.root(name, shown(schema, titles)) do
      {:ok,
       %{field: name, label: field["label"], type: type(schema), unit: unit(schema), root: root}}
    end
  end

  defp attribute(_field, _key, _titles), do: {:error, "a field has no name or no schema"}

  # The field's schema as a person reads its value: an enum's members as their labels, and a
  # reference as its id or the title `titles` names for its entity. A marked leaf leaves as a
  # pseudonym of what the application holds, so it is checked as the application holds it.
  defp shown(%{@marker => _marker} = leaf, _titles), do: leaf

  defp shown(%{"items" => %{} = items} = node, titles),
    do: %{node | "items" => shown(items, titles)}

  defp shown(%{"properties" => %{} = members} = node, titles),
    do: %{node | "properties" => Map.new(members, fn {name, s} -> {name, shown(s, titles)} end)}

  defp shown(%{"enum" => members} = leaf, _titles) when is_list(members) do
    labels = Map.get(leaf, "x-ehos-contract-enum-labels", %{})
    %{leaf | "enum" => Enum.map(members, &Map.get(labels, &1, &1))}
  end

  defp shown(%{"x-ehos-contract-refers-to" => entity} = leaf, titles) do
    case titles do
      %{^entity => %{} = title} -> %{"anyOf" => [leaf, shown(title, %{})]}
      _no_title -> leaf
    end
  end

  defp shown(leaf, _titles), do: leaf

  # What a document says its field is: a leaf's contract type, or the kind of its container.
  defp type(%{"x-ehos-contract-type" => type}) when is_binary(type), do: type
  defp type(%{"type" => "array"}), do: "list"
  defp type(%{"type" => ["array", "null"]}), do: "list"
  defp type(_object), do: "object"

  defp unit(%{"items" => %{} = items}), do: unit(items)

  defp unit(%{"properties" => %{} = members}) do
    units = for {name, member} <- members, unit = unit(member), into: %{}, do: {name, unit}
    if units == %{}, do: nil, else: units
  end

  defp unit(leaf), do: leaf["x-ehos-contract-unit"]

  defp in_force(format, format), do: :ok
  defp in_force(_other, _in_force), do: {:error, :format_changed}

  defp units_fit(entry, documents) do
    if length(documents) * entry.units_bytes <= Ehos.Ei.max_answer_bytes(),
      do: :ok,
      else: {:error, :answer_too_large}
  end

  # Answers every raise: an identifier the pseudonyms cannot take raises in
  # `Ehos.Ei.PageCheck.hidden/3`.
  defp checked(entry, read, documents) do
    pseudonym = PageCheck.pseudonym(read)
    PageCheck.each(documents, &document(entry, pseudonym, &1))
  rescue
    error -> invalid("the page could not be checked (#{inspect(error.__struct__)})")
  end

  defp document(entry, pseudonym, %{"key" => key, "attributes" => attributes} = document)
       when is_list(attributes) do
    with :ok <- members(document, @document, "a document is not an object of #{names()}"),
         :ok <- labelled(entry, document["label"]),
         {:ok, shown_key} <- ViewPage.key(entry.rows, pseudonym, key, "a document's key"),
         {:ok, given} <- by_field(entry, attributes),
         :ok <- same_fields(entry, given),
         {:ok, attributes} <- attributes(entry, pseudonym, given),
         :ok <- same_key(entry, key, given),
         {:ok, title} <- title(entry, pseudonym, document["title"], shown_key),
         :ok <- same_title(entry, document["title"], given) do
      {:ok,
       %{
         key: shown_key,
         title: title,
         date: date(entry.date, attributes),
         label: entry.label,
         attributes: attributes
       }}
    end
  end

  defp document(_entry, _pseudonym, _document),
    do: invalid("a document is not an object of #{names()}")

  # The value the document's own attribute shows, checked with it.
  defp date(nil, _attributes), do: nil
  defp date(field, attributes), do: Enum.find(attributes, &(&1.field == field)).value

  defp names, do: "attributes, key, label and title"

  defp members(object, members, why) do
    if object |> Map.keys() |> Enum.sort() == members, do: :ok, else: invalid(why)
  end

  defp labelled(%{label: label}, label), do: :ok
  defp labelled(_entry, _label), do: invalid("a document's label is not its view's label")

  defp attributes(entry, pseudonym, given),
    do: PageCheck.each(entry.attributes, &attribute_value(&1, given[&1.field], entry, pseudonym))

  # Each attribute by its field, those of a field EHOS could not read deleted.
  defp by_field(entry, attributes) do
    with {:ok, attributes} <- PageCheck.each(attributes, &attribute_shape/1) do
      kept = Enum.reject(attributes, &(&1["field"] in entry.rows.dropped))
      fields = Enum.map(kept, & &1["field"])

      if fields == Enum.uniq(fields),
        do: {:ok, Map.new(kept, &{&1["field"], &1})},
        else: invalid("a document has two attributes of one field")
    end
  end

  defp attribute_shape(%{"field" => field} = attribute) when is_binary(field) do
    with :ok <-
           members(
             attribute,
             @attribute,
             "an attribute is not an object of field, label, " <>
               "type and value"
           ),
         do: {:ok, attribute}
  end

  defp attribute_shape(_attribute),
    do: invalid("an attribute is not an object of field, label, type and value")

  defp same_fields(entry, given) do
    fields = Enum.map(entry.attributes, & &1.field)

    case {Map.keys(given) -- fields, fields -- Map.keys(given)} do
      {[], []} ->
        :ok

      {[], missing} ->
        invalid("a document has no attribute of #{PageCheck.fields(missing, "of the view")}")

      {extra, _missing} ->
        unexported = PageCheck.fields(extra, "that the view does not export")
        invalid("a document has an attribute of #{unexported}")
    end
  end

  defp attribute_value(attribute, given, entry, pseudonym) do
    cond do
      {given["label"], given["type"]} != {attribute.label, attribute.type} ->
        invalid("the attribute of the field #{attribute.field} is not its field's label and type")

      not PageCheck.valid?(given["value"], attribute.root) ->
        invalid("a value of the field #{attribute.field} is not valid against its schema")

      true ->
        schema = entry.rows.fields[attribute.field].schema

        {:ok,
         %{
           field: attribute.field,
           label: attribute.label,
           type: attribute.type,
           unit: attribute.unit,
           value: PageCheck.hidden(given["value"], schema, pseudonym)
         }}
    end
  end

  # The key and the title are the document's own, so neither says anything that its attributes do
  # not: a page whose application put another value there is withheld.
  defp same_key(entry, key, given) do
    same? =
      entry.rows.key
      |> Enum.zip(key)
      |> Enum.all?(fn {name, part} ->
        read(part, entry.rows.fields[name].schema) == given[name]["value"]
      end)

    if same?, do: :ok, else: invalid("a document's key is not the values of its key fields")
  end

  # The value of a key field as a person reads it, as `shown/2` says of its schema.
  defp read(part, %{@marker => _marker}), do: part
  defp read(part, %{"x-ehos-contract-enum-labels" => labels}), do: Map.get(labels, part, part)
  defp read(part, _schema), do: part

  defp same_title(%{title: %{field: field}} = entry, title, given) when title != nil do
    if is_map_key(entry.rows.fields[field].schema, "x-ehos-contract-refers-to") or
         given[field]["value"] == title,
       do: :ok,
       else: invalid("a document's title is not the value of its field #{field}")
  end

  defp same_title(_entry, _title, _given), do: :ok

  defp title(%{title: nil}, _pseudonym, nil, key), do: {:ok, keyed(key)}

  defp title(%{title: nil}, _pseudonym, _title, _key),
    do: invalid("a document has a title, and its view names no field that titles it")

  defp title(_entry, _pseudonym, nil, key), do: {:ok, keyed(key)}

  defp title(%{title: %{field: field, root: root}} = entry, pseudonym, title, _key) do
    if PageCheck.part?(title) and PageCheck.valid?(title, root),
      do: {:ok, title |> PageCheck.hidden(entry.rows.fields[field].schema, pseudonym) |> text()},
      else: invalid("a document's title is not valid against the schema of the field #{field}")
  end

  defp keyed(key), do: Enum.map_join(key, "/", &text/1)

  defp text(part) when is_binary(part), do: part
  defp text(part), do: to_string(part)

  defp invalid(why), do: {:error, {:invalid_value, why}}
end

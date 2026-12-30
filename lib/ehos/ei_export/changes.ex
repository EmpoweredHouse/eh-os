defmodule Ehos.EiExport.Changes do
  @moduledoc """
  What a promotion's review shows of the export (D-EI): of production's export document and the
  candidate's, each value that starts or stops leaving for the `ei` role, or that leaves on both
  sides another way, and whether the description of the business leaves (`changes/3`); and the
  fields of the values that widen authority (`personal_started/3`, D-119): its approver also holds
  `ehos.application.register` there. `Ehos.EiReads.export/2` takes the values that leave now from
  it too, as those that start against no document.

  A view leaves when it is exportable, named by its table, and a field of it when its exit is one
  EHOS knows, as the role is given them (`Ehos.EiExport.Document.entries/1`). No document, or one
  EHOS refused, lets no view leave. A value is a leaf of the field's schema, at the `path` of the
  properties that lead to it, as the document's `untyped_ids` names one: `[]` for a field of one
  value, and an array adds nothing. It leaves as a pseudonym where it carries `x-ehos-pseudonym`,
  and as it is otherwise, as the role puts pseudonyms in.

  An identifier was a pseudonym for recipients when production's document lets it out as one, or
  when another document that recipients read by last did (`changes/3`). It is known by
  the entity it refers to, or one of the same subject, whatever the view, the field and the path, and
  by its place: the view's name or its read model, the field and the path. So one that starts to leave
  as it is, such as from another view, is an `exit` that widens, not a value that starts. One that
  refers to no entity is known by its place alone, so also when only the view's table has another name.

  A value that leaves on both sides is listed by the first of these that applies:

    * it left as a pseudonym and leaves as it is (`exit`), whatever else about it changed;
    * another value took its place: the old one stops, and the new one starts beside it. Another
      has another contract type or refers to another entity; or, where both leave the same way,
      its pseudonym is of another entity, or only one of them is text a person writes or an
      identifier with no referent;
    * it left as it is and leaves as a pseudonym (`exit`);
    * its field's personal mark came or went (`personal`).

  A label, a unit, an enum's words, a bound or a null that changes alone is not listed, nor is a
  value that becomes a list of it, whose path is the same. Two values of one type that refer to the
  same entity, or to none, and have the same marks, such as two texts, are one value here, so one
  that took the other's place is not listed. A value that moves to another path of its field stops
  at one and starts at the other.

  A view that leaves on both sides is listed when a value changes, or when whether it is also read
  as documents does; not when its title, its date or its medium alone does, since the same values
  leave. When another contract or read model stands behind its name, the old view stops, and the
  new one starts right after it. A view that starts or stops lists every value, so that the two can
  be compared, also where only the name of the view's table is new.
  """

  alias Ehos.EiExport.Document

  @typedoc """
  A value that starts or stops leaving, or that leaves on both sides with another exit or personal
  mark. Two of one place, `stops` and then `starts`, are a value and the one that took its place.
  Each has its field and the path to it in the field's value; its exit on each side, nil where it
  does not leave; and, as it is on the side shown, the candidate's where it leaves: whether its
  field is marked personal and let out though; whether a person writes it, as its leaf's
  `x-ehos-contract-text` says; whether it is an identifier with no referent, as the document's
  `untyped_ids` names it, however it leaves; and whether it widens authority: it is personal and
  starts to leave, or it now leaves as it is where it was a pseudonym for recipients. `from` is
  `pseudonym` for each of the latter, also where production does not let it out at that place:
  recipients have the pseudonym from another then, which `elsewhere` says; of more than one, `from`
  of `pseudonym` gives `ehos.person`.
  `pseudonym` says of each side whose pseudonym it is, by the leaf's `x-ehos-pseudonym`, and nil
  where it is none: a subject of the application, `ehos.person`, which is one person's in every
  application, or `untyped:id`.
  """
  @type value_change :: %{
          field: String.t(),
          path: [String.t()],
          label: String.t() | nil,
          change: String.t(),
          from: String.t() | nil,
          to: String.t() | nil,
          pseudonym: %{from: String.t() | nil, to: String.t() | nil},
          elsewhere: boolean(),
          personal: boolean(),
          free_text: boolean(),
          untyped_id: boolean(),
          widens: boolean()
        }

  @typedoc """
  A view that starts or stops leaving, or whose values or reading as documents change (`changes`):
  whether it is read as documents on each side, false where it does not leave, and its values that
  change, every one of a view that starts or stops. Two of one name, `stops` and then `starts`, are
  a read model and the one that took its place.
  """
  @type view_change :: %{
          view: String.t(),
          label: String.t() | nil,
          contract: String.t(),
          read_model: String.t(),
          change: String.t(),
          document: %{from: boolean(), to: boolean()},
          fields: [value_change()]
        }

  @typedoc """
  What changes for the `ei` role: whether the description of the application's business leaves on
  each side, which it does while a view leaves; the views that change; and whether a value widens
  authority.
  """
  @type t :: %{
          description: %{from: boolean(), to: boolean()},
          views: [view_change()],
          widens: boolean()
        }

  @doc """
  What of `to`, the candidate's export document, leaves that `from`, production's, does not let
  out, and what stops leaving (`t:t/0`), each decoded as kept, or nil for none; `widens` when a
  value does. The views and values that start or change come in `to`'s order, one whose place
  another took right before that other, then those that stop in `from`'s; a field's values by their
  paths. A document compared with itself changes nothing.

  Recipients hold the pseudonyms of `from`, and of each document of `let_out`: the others that
  production let out last, or may have (`Ehos.Deployments.ei_exports_let_out/1`).
  """
  @spec changes(map() | nil, map() | nil, [map()]) :: t()
  def changes(from, to, let_out \\ []) do
    {before, now} = {leaving(from), leaving(to)}
    views = view_changes(before, now, Enum.map(List.wrap(from) ++ let_out, &held/1))

    %{
      description: %{from: before != [], to: now != []},
      views: views,
      widens: Enum.any?(views, fn view -> Enum.any?(view.fields, & &1.widens) end)
    }
  end

  @doc """
  The fields, as `view.field`, in `to`'s order, of the values that widen authority as
  `changes/3` gives them: a promotion that starts to let one out widens authority (D-119).
  """
  @spec personal_started(map() | nil, map() | nil, [map()]) :: [String.t()]
  def personal_started(from, to, let_out \\ []) do
    for %{view: view, fields: values} <- changes(from, to, let_out).views,
        %{widens: true, field: field} <- values,
        uniq: true,
        do: view <> "." <> field
  end

  defp leaving(nil), do: []

  defp leaving(document) do
    untyped =
      for %{"view" => view, "field" => field, "path" => path} <-
            Map.get(document, "untyped_ids", []),
          into: MapSet.new(),
          do: {view, field, path}

    for %{entry: %{"exportable" => true, "name" => name} = view} <- Document.entries(document),
        is_binary(name),
        do: {name, %{view: view, values: values(view, untyped)}}
  end

  # What recipients hold of a document: whose pseudonym each identifier is that it let out as one, by
  # each thing that identifier is known by; and what it let out as it is, by the place.
  defp held(document) do
    values = for {_name, side} <- leaving(document), value <- side.values, do: {side.view, value}
    {pseudonyms, plain} = Enum.split_with(values, fn {_view, value} -> value.pseudonym end)
    subjects = Map.new(document["entities"], &{&1["name"], &1["subject"]})

    # A subject's pseudonym tells the subject itself, also where the value refers to no entity.
    whose =
      for {view, value} <- pseudonyms,
          known <- [{:subject, value.pseudonym} | known_by(view, value, subjects)],
          do: {known, value.pseudonym}

    %{
      subjects: subjects,
      whose:
        whose
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.new(fn {known, pseudonyms} -> {known, telling_most(pseudonyms)} end),
      # One read model behind two views, with a pseudonym in one of them, counts as the pseudonym.
      plain:
        MapSet.difference(
          MapSet.new(plain, fn {view, value} -> as_it_is(view, value) end),
          MapSet.new(pseudonyms, fn {view, value} -> as_it_is(view, value) end)
        )
    }
  end

  # What an identifier is known by: its place under the view's name, which is its table's, and under
  # the read model, which keeps its contract and its name when the table gets another; the entity it
  # refers to; and that entity's subject in the document, as entities of one share their identifiers.
  defp known_by(view, %{kind: {_type, entity}} = value, subjects) do
    [
      {:view, view["name"], place(value)},
      {:read_model, view["contract"], view["read_model"], place(value)}
    ] ++ for {by, name} <- [entity: entity, subject: subjects[entity]], name, do: {by, name}
  end

  # Of the pseudonyms that recipients have of one identifier, a person's of EHOS tells the most: it
  # is the same in every application.
  defp telling_most(pseudonyms),
    do: Enum.find(pseudonyms, List.first(pseudonyms), &(&1 == "ehos.person"))

  # A value of one read model, whatever its table is named, at one place, of one kind.
  defp as_it_is(view, value),
    do: {view["contract"], view["read_model"], place(value), value.kind}

  defp values(view, untyped) do
    for field <- view["fields"], {path, leaf} <- leaves(field["schema"], []) do
      free_text = leaf["x-ehos-contract-text"] == true
      untyped_id = MapSet.member?(untyped, {view["name"], field["name"], path})

      %{
        field: field["name"],
        path: path,
        label: field["label"],
        exit: if(Map.has_key?(leaf, "x-ehos-pseudonym"), do: "pseudonym", else: "plain"),
        pseudonym: leaf["x-ehos-pseudonym"],
        personal: field["personal_allowed"] == true,
        free_text: free_text,
        untyped_id: untyped_id,
        kind: {leaf["x-ehos-contract-type"], leaf["x-ehos-contract-refers-to"]},
        marks: {free_text, untyped_id}
      }
    end
  end

  # Each leaf of a schema the meta-schema accepted, with the names of the properties that lead to
  # it, in their order; an array's items add no name.
  defp leaves(%{"properties" => properties}, path) do
    properties
    |> Enum.sort_by(fn {name, _node} -> name end)
    |> Enum.flat_map(fn {name, node} -> leaves(node, path ++ [name]) end)
  end

  defp leaves(%{"items" => items}, path), do: leaves(items, path)
  defp leaves(leaf, path), do: [{path, leaf}]

  defp view_changes(before, now, held) do
    by_name = Map.new(before)
    names = MapSet.new(now, &elem(&1, 0))

    Enum.flat_map(now, fn {name, side} ->
      view_change(Map.get(by_name, name), side, &pseudonym_of(&1, side.view, held))
    end) ++
      for {name, side} <- before,
          not MapSet.member?(names, name),
          do: view_entry(side, nil, "stops", stopped(side.values))
  end

  # Whose pseudonym a value of `view` was for recipients, by anything it is known by, or nil: another
  # name for a view, a field or a member of it is no way around the rule. One that a document let out
  # as it is, there and of the same kind, was no pseudonym in it, and each document is asked apart.
  defp pseudonym_of(value, view, held) do
    telling_most(
      for document <- held,
          not MapSet.member?(document.plain, as_it_is(view, value)),
          known <- known_by(view, value, document.subjects),
          whose = document.whose[known],
          do: whose
    )
  end

  defp view_change(nil, now, pseudonym_of),
    do: [view_entry(nil, now, "starts", Enum.map(now.values, &started(&1, pseudonym_of)))]

  defp view_change(before, now, pseudonym_of) do
    values = value_changes(before.values, now.values, pseudonym_of)

    cond do
      read_model(before) != read_model(now) ->
        [
          view_entry(before, nil, "stops", stopped(before.values)),
          view_entry(nil, now, "starts", Enum.map(now.values, &started(&1, pseudonym_of)))
        ]

      values != [] or document?(before) != document?(now) ->
        [view_entry(before, now, "changes", values)]

      true ->
        []
    end
  end

  defp read_model(%{view: view}), do: {view["contract"], view["read_model"]}

  defp stopped(values), do: Enum.map(values, &value_entry("stops", &1, nil))

  # A value that production does not let out at its place, or lets another out there.
  defp started(%{exit: "plain"} = value, pseudonym_of) do
    case pseudonym_of.(value) do
      nil ->
        value_entry("starts", nil, value)

      subject ->
        known = %{value | exit: "pseudonym", pseudonym: subject}
        %{value_entry("exit", known, value) | elsewhere: true}
    end
  end

  defp started(value, _pseudonym_of), do: value_entry("starts", nil, value)

  defp view_entry(before, now, change, values) do
    view = (now || before).view

    %{
      view: view["name"],
      label: view["label"],
      contract: view["contract"],
      read_model: view["read_model"],
      change: change,
      document: %{from: document?(before), to: document?(now)},
      fields: values
    }
  end

  defp document?(nil), do: false
  defp document?(%{view: view}), do: view["document"] == true

  defp value_changes(before, now, pseudonym_of) do
    by_place = by_place(before)
    places = MapSet.new(now, &place/1)

    Enum.flat_map(now, &value_change(Map.get(by_place, place(&1)), &1, pseudonym_of)) ++
      for value <- before,
          not MapSet.member?(places, place(value)),
          do: value_entry("stops", value, nil)
  end

  defp by_place(values), do: Map.new(values, &{place(&1), &1})

  defp place(%{field: field, path: path}), do: {field, path}

  defp value_change(nil, now, pseudonym_of), do: [started(now, pseudonym_of)]

  # Production's pseudonym is what shows that the value named someone, so one that now leaves as it
  # is stays one entry that widens, whatever else about it changed.
  defp value_change(%{exit: "pseudonym"} = before, %{exit: "plain"} = now, _pseudonym_of),
    do: [value_entry("exit", before, now)]

  defp value_change(before, now, pseudonym_of) do
    cond do
      another?(before, now) ->
        [value_entry("stops", before, nil), started(now, pseudonym_of)]

      before.exit != now.exit ->
        [value_entry("exit", before, now)]

      before.personal != now.personal ->
        [value_entry("personal", before, now)]

      true ->
        []
    end
  end

  # The marks follow from the exit: a pseudonym is never text a person writes, and an identifier
  # with no referent has one once it is `ehos.person`'s. So they tell two values apart only where
  # both leave the same way.
  defp another?(%{exit: exit} = before, %{exit: exit} = now),
    do: {before.kind, before.pseudonym, before.marks} != {now.kind, now.pseudonym, now.marks}

  defp another?(before, now), do: before.kind != now.kind

  defp value_entry(change, before, now) do
    shown = now || before

    %{
      field: shown.field,
      path: shown.path,
      label: shown.label,
      change: change,
      from: before && before.exit,
      to: now && now.exit,
      pseudonym: %{from: before && before.pseudonym, to: now && now.pseudonym},
      elsewhere: false,
      personal: shown.personal,
      free_text: shown.free_text,
      untyped_id: shown.untyped_id,
      widens: widens?(change, now)
    }
  end

  # D-119: a personal value that starts to leave, or any value that leaves as it is where it was a
  # pseudonym: the document that let it out is the evidence that it names a person or a marked
  # entity, whether or not its field is marked personal.
  defp widens?("starts", %{personal: true}), do: true
  defp widens?("exit", %{exit: "plain"}), do: true
  defp widens?(_change, _now), do: false
end

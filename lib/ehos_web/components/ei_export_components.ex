defmodule EhosWeb.EiExportComponents do
  @moduledoc """
  Shows what leaves to recipients, the systems outside the installation that read through the role
  `ei` (D-EI), as `Ehos.EiExport.changes/3` gives it: what a promotion changes, on its page, and
  what an application lets out, in the tab Empowered Intelligence. A view is a row that counts its
  values and what a person must check in them, and opens their table. Each value has its label, its
  field in the code and how it leaves.

  To check are a personal value, one that was a pseudonym for recipients and leaves as it is, one
  that the contract no longer marks personal, one that took another's place, one that a person
  writes, and an identifier with no referent that leaves as it is. The first two stand out where
  they widen authority. A value that leaves as the pseudonym of a person of EHOS says so, and so
  does one that was it for recipients and leaves as it is. The card then says that this pseudonym is
  the same in every application. These are the contracts' marks, so a row also counts the values
  that start to leave as they are with none, and says "nothing" only where no such value starts. A
  view or a value that took another's place says so, and so does the one whose place it took. A
  label is isolated in `<bdi>`, as a capability's is (D-75).
  """

  use EhosWeb, :html

  attr :export, :map, required: true, doc: "the review's `ei_export`"
  attr :environment, :string, required: true, doc: "the name of the environment promoted to"
  attr :id, :string, required: true

  @doc """
  What the list of a promotion's changes says of the review's `ei_export` when no view changes:
  "none", and why nothing leaves, where a document is missing or refused.
  """
  @spec ei_export_unchanged(map()) :: Phoenix.LiveView.Rendered.t()
  def ei_export_unchanged(assigns) do
    ~H"""
    <span id={@id} class="block space-y-2">
      <.whole export={@export} environment={@environment} id={@id} />
      <span class="block">none</span>
    </span>
    """
  end

  attr :export, :map, required: true, doc: "the review's `ei_export`"
  attr :environment, :string, required: true, doc: "the name of the environment promoted to"
  attr :id, :string, required: true

  @doc "The card of the views that the review's `ei_export` changes, when there is one."
  @spec ei_export_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def ei_export_changes(assigns) do
    ~H"""
    <.table_card
      :if={@export.views != []}
      id={@id}
      title="Changes for recipients"
      count={length(@export.views)}
    >
      <:description>
        What changes in what leaves {@environment} for recipients, the systems outside the
        installation such as Empowered Intelligence. If you approve, {views_said(@export.views)}.
        EHOS marks only what the contracts say of a value. Open each view to read its values.
        <.docs_link path="architecture/authority/recipients.md">What leaves</.docs_link>
      </:description>
      <:actions :if={match?([_, _ | _], @export.views)}>
        <.button id={"#{@id}-open-all"} phx-click={all_rows(@id, true)}>Open all</.button>
        <.button id={"#{@id}-close-all"} phx-click={all_rows(@id, false)} hidden>Close all</.button>
      </:actions>
      <:notice :if={whole?(@export)}>
        <div class="space-y-2 text-sm">
          <.whole export={@export} environment={@environment} id={@id} />
        </div>
      </:notice>
      <:empty>none</:empty>
      <.ei_export_views id={"#{@id}-views"} views={@export.views} approval />
      <:foot :if={pseudonyms?(@export.views)}>
        <span class="text-fg-tertiary">
          A pseudonym is a code that EHOS puts in place of the value, the same one each time. A
          recipient can tell that rows are about the same person or thing, but not which one.
          <span :if={ehos_person?(@export.views)} data-mark="ehos-person">
            The pseudonym of a person who signs in through EHOS is the same in every application. So a
            recipient can join what the applications let out about that person.
          </span>
        </span>
      </:foot>
    </.table_card>
    """
  end

  # What holds for the whole export, not for one view of it.
  attr :export, :map, required: true
  attr :environment, :string, required: true
  attr :id, :string, required: true

  defp whole(assigns) do
    ~H"""
    <span
      :if={@export.from && @export.from.state == "paused"}
      id={"#{@id}-from-paused"}
      class="block"
    >
      EHOS refused the export document of the deployment that was current in {@environment} at
      the request. No view and no business description of the application left {@environment} then.
    </span>
    <span :if={@export.to.state == "paused"} id={"#{@id}-paused"} class="block">
      EHOS refused the export document of the candidate. If you approve the promotion, no
      view and no business description of the application leaves {@environment}. Recipients see that the export is paused, but not the reasons. The reasons:
      <span :for={reason <- @export.to.reasons} class="block font-mono text-xs">
        {reason}
      </span>
    </span>
    <span :if={@export.to.state == "none"} id={"#{@id}-none"} class="block">
      The candidate has no export document. If you approve the promotion, nothing of the
      application leaves {@environment}.
    </span>
    <span :if={description_said(@export.description)} id={"#{@id}-description"} class="block">
      {description_said(@export.description)}
    </span>
    """
  end

  defp whole?(%{from: from, to: to, description: description}),
    do:
      (from != nil and from.state == "paused") or to.state in ["paused", "none"] or
        description_said(description) != nil

  attr :id, :string, required: true
  attr :views, :list, required: true, doc: "as `Ehos.EiExport.changes/3` gives them"

  attr :approval, :boolean,
    default: false,
    doc: "whether they change with an approval; otherwise they leave now"

  @doc "The table of views, a row for each, which opens its values."
  @spec ei_export_views(map()) :: Phoenix.LiveView.Rendered.t()
  def ei_export_views(assigns) do
    ~H"""
    <.table id={@id} rows={rows(@views, @id)} row_id={& &1.id}>
      <:col :let={row} label="View, name in the code">
        <span class="ei-export-view" data-view={row.of.view} data-change={row.of.change}>
          <.detail_toggle for={row.id}>
            <%!-- The team writes the label, up to 256 characters: it wraps, so that "To check" stays in sight. --%>
            <bdi class="inline-block min-w-32 max-w-64 text-left font-medium whitespace-normal [overflow-wrap:anywhere]">
              {row.of.label || row.of.view}
            </bdi>
          </.detail_toggle>
        </span>
        <span class="mt-1 ml-5 block min-w-32 max-w-64">
          <.code_name>{row.of.view}</.code_name>
        </span>
      </:col>
      <%!-- Beside the view, and its lines wrap: a phone shows the first two columns alone, so the
      view's name in the code stands under its label. --%>
      <:col :let={row} label="To check">
        <span
          :for={check <- checks(row.of)}
          class="mb-1 block min-w-36 last:mb-0"
          data-check={check.mark}
          data-widens={to_string(@approval and check.widens?)}
        >
          <.badge :if={@approval and check.widens?} kind={:accent}>{check.said}</.badge>
          <.to_check :if={!(@approval and check.widens?)}>{check.said}</.to_check>
        </span>
        <span :if={unmarked_said(row.of)} class="block min-w-36 text-fg-tertiary">
          {unmarked_said(row.of)}
        </span>
      </:col>
      <:col :let={row} label={if @approval, do: "If you approve", else: "Leaves"}>
        <span class="block text-fg">{if @approval, do: view_said(row.of), else: "As rows"}</span>
        <span :if={document_said(row.of)} data-mark="document">{document_said(row.of)}</span>
        <span :if={row.place_taken?} class="block" data-mark="place-taken">
          Another read model takes its place, under the same name.
        </span>
        <span :if={row.took_place?} class="block" data-mark="replaced">
          It is another read model than before, under the same name.
        </span>
      </:col>
      <:col :let={row} label="Values">
        <span class="block whitespace-nowrap text-fg">{values_said(row.of)}</span>
        <span :if={pseudonyms_said(row.of)} class="whitespace-nowrap">
          {pseudonyms_said(row.of)}
        </span>
      </:col>
      <:detail :let={row}>
        <.values id={"#{row.id}-values"} view={row.of} />
      </:detail>
    </.table>
    """
  end

  # The values of a view that start or stop leaving, or change. How each leaves now is said of a
  # view that leaves already, since nothing of one that starts left before.
  attr :id, :string, required: true
  attr :view, :map, required: true

  defp values(assigns) do
    assigns = assign(assigns, :before?, assigns.view.change != "starts")

    ~H"""
    <%!-- It takes no part in the widths of the columns, which so stay in place when a row opens. One
    class does it: a page that is open during an upgrade gets this markup with its old styles, and
    "w-0 min-w-full" without the second of the two leaves the values no width. --%>
    <div
      class="contain-inline-size space-y-3 pl-5 text-[13px]"
      data-view={@view.view}
      data-change={@view.change}
    >
      <p>
        In the code, this view is the read model
        <.code_name>{@view.read_model}</.code_name>
        of the contract <.code_name>{@view.contract}</.code_name>.
      </p>
      <p :if={@view.change == "stops"}>
        If you approve, no value of it leaves. A recipient keeps what it read before.
      </p>
      <%!-- Not `table/1`: its columns stay at one place from view to view, so they can be compared. --%>
      <div :if={@view.fields != []} class="overflow-x-auto rounded-lg border border-line-faint">
        <table id={@id} class="w-full min-w-[46rem] table-fixed">
          <thead>
            <tr>
              <th class={[table_head_class(), "w-[24%]"]}>Value</th>
              <th class={[table_head_class(), "w-[24%]"]}>In the code</th>
              <th :if={@before?} class={[table_head_class(), "w-[14%]"]}>Now</th>
              <th class={[table_head_class(), "w-[14%]"]}>
                {if @before?, do: "If you approve", else: "Leaves"}
              </th>
              <th class={table_head_class()}>Note</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={row <- rows(@view.fields, @id)}
              id={row.id}
              class="ei-export-field"
              data-field={row.of.field}
              data-path={Enum.join(row.of.path, ".")}
              data-change={row.of.change}
            >
              <td class={value_cell_class()}>
                <bdi :if={row.of.label} class="text-fg">{row.of.label}</bdi>
                <span :if={!row.of.label} class="text-fg-tertiary">no label</span>
              </td>
              <td class={value_cell_class()}>
                <.code_name>{Enum.join([row.of.field | row.of.path], ".")}</.code_name>
              </td>
              <td :if={@before?} class={value_cell_class()}><.leaves how={now(row.of)} /></td>
              <td class={value_cell_class()}><.leaves how={row.of.to} /></td>
              <td class={value_cell_class()}>
                <span
                  :for={{mark, check?, said} <- notes(row)}
                  class="mb-1 block last:mb-0"
                  data-mark={mark}
                >
                  <.to_check :if={check?}>{said}</.to_check>
                  <span :if={!check?}>{said}</span>
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  # Lower than a cell of `table/1`, since a view can have many values.
  defp value_cell_class,
    do: "border-t border-line-faint px-4 py-2 align-top text-fg-secondary"

  # A value does not leave from here now where recipients have its pseudonym from another place.
  defp now(%{elsewhere: true}), do: nil
  defp now(%{from: from}), do: from

  attr :how, :string, required: true, doc: "`plain`, `pseudonym`, or nil where it does not leave"

  defp leaves(%{how: "pseudonym"} = assigns),
    do: ~H|<.badge title="A code that EHOS puts in place of the value">pseudonym</.badge>|

  defp leaves(%{how: "plain"} = assigns), do: ~H|<span class="text-fg">As it is</span>|
  defp leaves(%{how: nil} = assigns), do: ~H|<span class="text-fg-tertiary">Does not leave</span>|

  slot :inner_block, required: true

  defp to_check(assigns) do
    ~H"""
    <span class="flex items-start gap-1.5 text-fg">
      <.icon name="hero-exclamation-triangle" class="mt-px size-4 shrink-0 text-fg-tertiary" />
      <span>{render_slot(@inner_block)}</span>
    </span>
    """
  end

  # A name of the application's code, set apart from the words of a label or a sentence. On one line,
  # so that no space comes between it and the full stop after it.
  slot :inner_block, required: true

  defp code_name(assigns),
    do: ~H|<code class={code_name_class()}>{render_slot(@inner_block)}</code>|

  defp code_name_class do
    "inline-block max-w-full rounded-sm border border-line-faint bg-surface-2 px-1.5 py-px " <>
      "font-mono text-[11.5px] [overflow-wrap:anywhere] text-fg-secondary"
  end

  # Opens or closes each row, as its `detail_toggle/1` does, and gives the other button its place.
  defp all_rows(id, open?) do
    {this, other} = if open?, do: {"open", "close"}, else: {"close", "open"}
    details = "##{id}-views > tbody > tr[id$='-detail']"

    if(open?,
      do: JS.remove_attribute("hidden", to: details),
      else: JS.set_attribute({"hidden", "hidden"}, to: details)
    )
    |> JS.set_attribute({"aria-expanded", to_string(open?)}, to: "##{id}-views button")
    |> JS.set_attribute({"hidden", "hidden"}, to: "##{id}-#{this}-all")
    |> JS.remove_attribute("hidden", to: "##{id}-#{other}-all")
    |> JS.focus(to: "##{id}-#{other}-all")
  end

  # Each view, or each value of a view, with an id of its own.
  defp rows(changes, id) do
    for {row, at} <- Enum.with_index(placed(changes)), do: Map.put(row, :id, "#{id}-#{at}")
  end

  # `Ehos.EiExport.changes/3` gives one that stops right before the one that took its place, so two
  # can have one name, and each says so.
  defp placed(changes) do
    beside = Enum.zip([[nil | changes], changes, Enum.drop(changes, 1) ++ [nil]])

    for {before, change, next} <- beside do
      %{
        of: change,
        took_place?: took_place?(before, change),
        place_taken?: took_place?(change, next)
      }
    end
  end

  # A value that takes a place and was a pseudonym for recipients is an `exit`.
  defp took_place?(%{change: "stops"} = before, %{change: change} = now)
       when change in ["starts", "exit"],
       do: name(before) == name(now)

  defp took_place?(_before, _change), do: false

  defp name(%{field: field, path: path}), do: {field, path}
  defp name(%{view: view}), do: view

  # Such as "2 views start to leave and 1 view changes".
  defp views_said(views) do
    [
      {"starts", "1 view starts to leave", "views start to leave"},
      {"stops", "1 view stops leaving", "views stop leaving"},
      {"changes", "1 view changes", "views change"}
    ]
    |> Enum.map(fn {change, one, many} ->
      counted(Enum.count(views, &(&1.change == change)), one, many)
    end)
    |> Enum.reject(&is_nil/1)
    |> case do
      [first, second, third] -> "#{first}, #{second} and #{third}"
      said -> Enum.join(said, " and ")
    end
  end

  defp counted(0, _one, _many), do: nil
  defp counted(1, one, _many), do: one
  defp counted(count, _one, many), do: "#{count} #{many}"

  # The approver consents to it with the first view: it tells the business of the whole application,
  # not of that view alone.
  defp description_said(%{from: false, to: true}),
    do:
      "The business description of the whole application also starts to leave, with each earlier " <>
        "change of it that EHOS recorded."

  defp description_said(%{from: true, to: false}),
    do: "The business description of the application also stops leaving."

  defp description_said(_same), do: nil

  defp view_said(%{change: "starts"}), do: "Starts to leave"
  defp view_said(%{change: "stops"}), do: "Stops leaving"
  defp view_said(%{change: "changes"}), do: "Changes"

  # A recipient turns documents into statements with a language model, so this is said apart.
  defp document_said(%{change: "starts", document: %{to: true}}), do: "Also as documents"

  defp document_said(%{change: "changes", document: %{from: false, to: true}}),
    do: "Starts to be read as documents"

  defp document_said(%{change: "changes", document: %{from: true, to: false}}),
    do: "Stops being read as documents"

  defp document_said(%{change: "stops", document: %{from: true}}),
    do: "Also stops being read as documents"

  defp document_said(_same), do: nil

  defp values_said(%{change: "starts", fields: fields}),
    do: counted(length(fields), "1 value", "values")

  defp values_said(%{change: "stops"}), do: "all stop"

  # A value and the one that took its place are one that changes.
  defp values_said(%{change: "changes", fields: fields}) do
    fields
    |> placed()
    |> Enum.count(&(not &1.place_taken?))
    |> counted("1 changes", "change") || "unchanged"
  end

  defp pseudonyms_said(%{change: "stops", fields: fields}) do
    fields
    |> Enum.count(&(&1.from == "pseudonym"))
    |> counted("1 left as a pseudonym", "left as pseudonyms")
  end

  defp pseudonyms_said(%{fields: fields}) do
    fields
    |> Enum.count(&(&1.to == "pseudonym"))
    |> counted("1 as a pseudonym", "as pseudonyms")
  end

  defp pseudonyms?(views) do
    Enum.any?(views, fn view -> Enum.any?(view.fields, &("pseudonym" in [&1.from, &1.to])) end)
  end

  # Whether a listed value leaves as the pseudonym of a person of EHOS, not of a subject that one
  # application has, or was it for recipients and leaves as it is.
  defp ehos_person?(views) do
    Enum.any?(views, fn view ->
      Enum.any?(view.fields, fn
        %{to: "plain", pseudonym: %{from: "ehos.person"}} -> true
        %{pseudonym: %{to: whose}} -> whose == "ehos.person"
      end)
    end)
  end

  # What a person must check in a view, the weightiest first. An identifier with no referent
  # that leaves as a pseudonym names nobody, so only its own row speaks of it.
  defp checks(%{fields: fields}) do
    values = placed(fields)

    for {mark, one, many} <- [
          {"personal", "1 personal value", "personal values"},
          {"no-pseudonym", "1 no longer a pseudonym", "no longer pseudonyms"},
          {"no-longer-personal", "1 no longer marked personal", "no longer marked personal"},
          {"replaced", "1 other value under the same name", "other values under the same names"},
          {"free-text", "1 text that a person writes", "texts that a person writes"},
          {"untyped-id", "1 identifier that can name a person",
           "identifiers that can name a person"}
        ],
        held = Enum.filter(values, &({mark, true} in marks(&1))),
        held != [] do
      %{
        mark: mark,
        said: counted(length(held), one, many),
        widens?: mark in ["personal", "no-pseudonym"] and Enum.any?(held, & &1.of.widens)
      }
    end
  end

  # The marks are the contracts' alone, so a value that starts to leave as it is with none needs a
  # look too, beside a marked one as well. "Values" counts the pseudonyms.
  defp unmarked_said(%{fields: fields} = view) do
    fields
    |> placed()
    |> Enum.count(&(&1.of.change == "starts" and &1.of.to == "plain" and not check?(&1)))
    |> counted("1 value with no mark", "values with no mark") ||
      if(checks(view) == [], do: "nothing")
  end

  defp check?(row), do: Enum.any?(marks(row), fn {_mark, check?} -> check? end)

  defp notes(row),
    do: for({mark, check?} <- marks(row), do: {mark, check?, said(mark, row.of)})

  # What a value's row says of it, and whether the approver must check it.
  defp marks(%{place_taken?: true}), do: [{"place-taken", false}]
  defp marks(%{of: %{to: nil}}), do: []

  defp marks(%{of: %{to: to} = value, took_place?: took_place?}) do
    for {mark, true, check?} <- [
          {"replaced", took_place?, true},
          {"personal", value.personal, true},
          {"no-longer-personal", value.change == "personal" and not value.personal, true},
          {"no-pseudonym", value.change == "exit" and to == "plain", true},
          {"free-text", value.free_text, true},
          {"untyped-id", value.untyped_id, to == "plain"},
          {"ehos-person", value.pseudonym.to == "ehos.person", false}
        ],
        do: {mark, check?}
  end

  defp said("place-taken", _value), do: "Another value takes its place, under the same name."
  defp said("replaced", _value), do: "It is another value than before, under the same name."

  defp said("personal", %{change: "personal"}), do: "The contract now marks this field personal."

  defp said("personal", _value),
    do: "The contract marks this field personal. The team of the application lets it out."

  defp said("no-longer-personal", _value),
    do: "The contract no longer marks this field personal."

  # The pseudonym of a person of EHOS is in the rows of each other application too.
  defp said("no-pseudonym", %{pseudonym: %{from: "ehos.person"}} = value),
    do:
      known(value, "the pseudonym of a person who signs in through EHOS") <>
        " If you approve, a recipient can see who the person is, also in what other applications " <>
        "let out."

  defp said("no-pseudonym", value),
    do:
      known(value, "a pseudonym") <>
        " If you approve, a recipient can see whom or what it names."

  defp said("free-text", _value),
    do: "A person writes this value, so it can hold any text, also personal data."

  defp said("ehos-person", _value),
    do: "It is the pseudonym of a person who signs in through EHOS."

  defp said("untyped-id", %{to: "pseudonym"}),
    do: "The contract does not say what this identifier names."

  defp said("untyped-id", _value),
    do: "The contract does not say what this identifier names. Make sure that it names no person."

  defp known(%{elsewhere: true}, as),
    do: "From another view, field or deployment, recipients know it as #{as}."

  defp known(_value, as), do: "Until now, recipients knew it as #{as}."
end

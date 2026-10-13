defmodule EhosWeb.AuditComponents do
  @moduledoc """
  How rows of the audit record are shown (D-39), on the record's page and on a person's own
  activity (D-82).

  A row's details are open under it, the width of the table, on a click on the row: a column of
  JSON beside six others was too narrow to read. They are shown as indented JSON, its keys, strings
  and other values each in their own colour from the design system's tokens. Colouring a decoded
  term takes a few lines here, where a highlighting library would bring its own colours.
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [badge: 1, icon: 1]

  alias Phoenix.LiveView.JS

  @doc "The rows of a stream of `Ehos.Audit.listed/0`, newest first, appended to only."
  attr :id, :string, required: true
  attr :rows, :any, required: true, doc: "a stream of listed rows"
  slot :empty, required: true, doc: "what the table says when it has no rows"

  def audit_table(assigns) do
    assigns =
      assign(assigns,
        th_class:
          "border-b border-line-soft px-4 py-3 text-left align-bottom font-mono text-[10px] " <>
            "font-normal uppercase tracking-[0.07em] whitespace-nowrap text-fg-tertiary",
        td_class: "px-4 py-3 align-top text-fg-secondary"
      )

    ~H"""
    <%!-- The table is the stream's container, each row a tbody of its own: the row, and its
         details under it. Its head is not an item of the stream, so rows are only appended. --%>
    <div class="relative overflow-x-auto rounded-lg border border-line-faint bg-surface-1">
      <table id={@id} phx-update="stream" class="w-full border-collapse text-[13px]">
        <thead id={"#{@id}-head"}>
          <tr>
            <th class={@th_class}>When</th>
            <th class={@th_class}>Who</th>
            <th class={@th_class}>Action</th>
            <th class={@th_class}>Outcome</th>
            <th class={@th_class}>Where</th>
            <th class={@th_class}>About</th>
            <th class={[@th_class, "w-0"]}><span class="sr-only">Details</span></th>
          </tr>
        </thead>
        <%!-- Rows are appended after it, so it is the last child only while there are none. --%>
        <tbody id={"#{@id}-empty"} class="hidden last:table-row-group">
          <tr>
            <td colspan="7" class="px-4 py-5 text-center text-[13px] text-fg-tertiary">
              {render_slot(@empty)}
            </td>
          </tr>
        </tbody>
        <tbody
          :for={{id, listed} <- @rows}
          id={id}
          class="border-b border-line-faint last:border-b-0"
        >
          <tr
            phx-click={details?(listed) && toggle(id)}
            class={[
              "transition-colors duration-200 ease-eh hover:bg-surface-2",
              details?(listed) && "cursor-pointer"
            ]}
          >
            <td class={@td_class}>
              <time
                class="eh-record whitespace-nowrap"
                datetime={DateTime.to_iso8601(listed.event.occurred_at)}
                title={DateTime.to_iso8601(listed.event.occurred_at)}
              >
                {Calendar.strftime(listed.event.occurred_at, "%Y-%m-%d %H:%M:%S")}
              </time>
            </td>
            <td class={@td_class}>{who(listed)}</td>
            <td class={@td_class}>
              <span class="font-mono text-[12.5px] text-fg">{listed.event.action}</span>
            </td>
            <td class={@td_class}>
              <.badge
                kind={if(listed.event.outcome == :refused, do: :error, else: :neutral)}
                class={["outcome", "outcome-#{listed.event.outcome}"]}
              >
                {listed.event.outcome}
              </.badge>
              <span
                :if={listed.event.reason}
                class="reason mt-1 block font-mono text-[11px] text-fg-tertiary"
              >
                {listed.event.reason}
              </span>
            </td>
            <td class={@td_class}>{where(listed.event)}</td>
            <td class={@td_class}>{listed.subject}</td>
            <td class={[@td_class, "w-0 text-right"]}>
              <button
                :if={details?(listed)}
                type="button"
                id={"#{id}-toggle"}
                aria-expanded="false"
                aria-controls={"#{id}-details"}
                class="group -m-1 rounded-sm p-1 text-fg-tertiary hover:text-fg"
              >
                <span class="sr-only">Details</span>
                <.icon
                  name="hero-chevron-down"
                  class="size-4 transition-transform duration-200 ease-eh group-aria-expanded:rotate-180"
                />
              </button>
            </td>
          </tr>
          <tr :if={details?(listed)} id={"#{id}-details"} hidden>
            <td colspan="7" class="px-4 pb-4">
              <pre class="details overflow-x-auto rounded-md border border-line-faint bg-surface-2 px-4 py-3 font-mono text-[12px] leading-relaxed"><span
                :for={{kind, text} <- json(listed.event.details)}
                class={kind && "json-#{kind} #{colour(kind)}"}
              >{text}</span></pre>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  defp details?(listed), do: listed.event.details != %{}

  defp toggle(id) do
    {"hidden", "hidden"}
    |> JS.toggle_attribute(to: "##{id}-details")
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{id}-toggle")
  end

  defp who(%{actor: actor}) when is_binary(actor), do: actor
  defp who(%{event: %{via: :release}}), do: "a release command"
  defp who(_listed), do: "nobody signed in"

  defp where(%{application: nil}), do: "the whole platform"
  defp where(%{application: application, environment: nil}), do: application.name

  defp where(%{application: application, environment: environment}),
    do: "#{application.name} in #{environment.name}"

  defp colour(:key), do: "text-fg-tertiary"
  defp colour(:string), do: "text-fg"
  defp colour(:literal), do: "text-accent-ink"
  defp colour(:punctuation), do: "text-fg-muted"

  @doc false
  # A decoded JSON value as pieces of its indented text, each with its kind, or nil for space.
  @spec json(term()) :: [{atom() | nil, String.t()}]
  def json(value), do: json(value, 0)

  defp json(map, _depth) when map == %{}, do: [{:punctuation, "{}"}]
  defp json([], _depth), do: [{:punctuation, "[]"}]

  defp json(map, depth) when is_map(map) do
    entries =
      for {key, value} <- Enum.sort_by(map, fn {key, _value} -> to_string(key) end) do
        [{:key, Jason.encode!(to_string(key))}, {:punctuation, ": "} | json(value, depth + 1)]
      end

    nested("{", entries, "}", depth)
  end

  defp json(list, depth) when is_list(list),
    do: nested("[", Enum.map(list, &json(&1, depth + 1)), "]", depth)

  defp json(string, _depth) when is_binary(string), do: [{:string, Jason.encode!(string)}]
  defp json(other, _depth), do: [{:literal, Jason.encode!(other)}]

  defp nested(open, items, close, depth) do
    inner = {nil, "\n" <> String.duplicate("  ", depth + 1)}
    items = Enum.intersperse(items, [{:punctuation, ","}, inner])

    List.flatten([
      {:punctuation, open},
      inner,
      items,
      {nil, "\n" <> String.duplicate("  ", depth)}
    ]) ++
      [{:punctuation, close}]
  end
end

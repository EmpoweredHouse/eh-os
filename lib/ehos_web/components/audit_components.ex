defmodule EhosWeb.AuditComponents do
  @moduledoc """
  Shows rows of the audit record (D-39), on the record's page and on a person's own activity
  (D-82).

  A row's details are open under it, the width of the table, on a click on the row: a column of
  JSON beside six others was too narrow to read. They are shown as indented JSON in colour
  (`EhosWeb.JSONComponents`).
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents,
    only: [badge: 1, icon: 1, table_head_class: 0, table_cell_class: 0]

  import EhosWeb.JSONComponents, only: [json_block: 1]

  alias Phoenix.LiveView.JS

  @doc "The rows of a stream of `t:Ehos.Audit.listed/0`, newest first, appended to only."
  attr :id, :string, required: true
  attr :rows, :any, required: true, doc: "a stream of listed rows"
  slot :empty, required: true, doc: "what the table says when it has no rows"

  @spec audit_table(map()) :: Phoenix.LiveView.Rendered.t()
  def audit_table(assigns) do
    assigns =
      assign(assigns, th_class: table_head_class(), td_class: [table_cell_class(), "align-top"])

    ~H"""
    <%!-- The table is the stream's container, each row a tbody of its own: the row, and its
         details under it. Once connected, LiveView keeps what is not an item of the stream, its
         head and the empty row, after the rows, so nothing here relies on the order of children:
         the head is drawn on top whatever its place, and the empty row asks whether a row is
         there. --%>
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
        <tbody
          id={"#{@id}_empty"}
          class="hidden [table:not(:has(>tbody.audit-row))_&]:table-row-group"
        >
          <tr>
            <td colspan="7" class="px-4 py-5 text-center text-[13px] text-fg-tertiary">
              {render_slot(@empty)}
            </td>
          </tr>
        </tbody>
        <tbody
          :for={{id, listed} <- @rows}
          id={id}
          class="audit-row"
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
                {Calendar.strftime(listed.event.occurred_at, "%Y-%m-%d %H:%M:%S UTC")}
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
                class={[
                  "group -m-1 rounded-sm p-1 text-fg-tertiary hover:text-fg focus-ring"
                ]}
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
              <.json_block value={listed.event.details} class="details" />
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
  defp who(%{event: %{via: :governance}}), do: "EHOS itself"
  defp who(_listed), do: "nobody signed in"

  defp where(%{application: nil}), do: "the whole platform"
  defp where(%{application: application, environment: nil}), do: application.name

  defp where(%{application: application, environment: environment}),
    do: "#{application.name} in #{environment.name}"
end

defmodule EhosWeb.AuditComponents do
  @moduledoc """
  How rows of the audit record are shown (D-39), on the record's page and on a person's own
  activity (D-82).
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [table: 1]

  @doc "The rows of a stream of `Ehos.Audit.listed/0`, newest first."
  attr :id, :string, required: true
  attr :rows, :any, required: true, doc: "a stream of listed rows"

  def audit_table(assigns) do
    ~H"""
    <%!-- Seven columns are wider than the layout's column; the table scrolls inside it. --%>
    <div class="overflow-x-auto">
      <.table id={@id} rows={@rows}>
        <:col :let={{_id, listed}} label="When">
          <span class="font-mono text-xs">{listed.event.occurred_at}</span>
        </:col>
        <:col :let={{_id, listed}} label="Who">{who(listed)}</:col>
        <:col :let={{_id, listed}} label="Action">
          <span class="font-mono text-sm">{listed.event.action}</span>
        </:col>
        <:col :let={{_id, listed}} label="Outcome">
          <span class={["outcome", "outcome-#{listed.event.outcome}"]}>
            {listed.event.outcome}
          </span>
          <span :if={listed.event.reason} class="reason">: {listed.event.reason}</span>
        </:col>
        <:col :let={{_id, listed}} label="Where">{where(listed.event)}</:col>
        <:col :let={{_id, listed}} label="About">{listed.subject}</:col>
        <:col :let={{_id, listed}} label="Details">
          <code :if={listed.event.details != %{}} class="text-xs break-all">
            {Jason.encode!(listed.event.details)}
          </code>
        </:col>
      </.table>
    </div>
    """
  end

  defp who(%{actor: actor}) when is_binary(actor), do: actor
  defp who(%{event: %{via: :release}}), do: "a release command"
  defp who(_listed), do: "nobody signed in"

  defp where(%{application: nil}), do: "the whole platform"
  defp where(%{application: application, environment: nil}), do: application.name

  defp where(%{application: application, environment: environment}),
    do: "#{application.name} in #{environment.name}"
end

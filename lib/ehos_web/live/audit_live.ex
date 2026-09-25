defmodule EhosWeb.AuditLive do
  @moduledoc """
  The audit record (D-39): the newest decisions the platform made, allowed and refused, inside the
  scopes where the viewer holds `ehos.audit.read`. Someone who holds it at the platform sees every
  row; someone who holds it for one application sees that application's.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.audit.read", scope: :anywhere

  alias Ehos.Audit

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Audit record
        <:subtitle>The newest {@limit} decisions within your scope, allowed and refused.</:subtitle>
      </.header>

      <%!-- Seven columns are wider than the layout's column; the table scrolls inside it. --%>
      <div class="overflow-x-auto">
        <.table id="audit-events" rows={@streams.events}>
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
    </Layouts.app>
    """
  end

  @limit 200

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only someone who reads the record somewhere this far.
    {:ok, events} = Audit.list_events(socket.assigns.current_scope, limit: @limit)

    {:ok,
     socket
     |> assign(:limit, @limit)
     |> stream(:events, events, dom_id: &"audit-events-#{&1.event.id}")}
  end

  defp who(%{actor: actor}) when is_binary(actor), do: actor
  defp who(%{event: %{via: :release}}), do: "a release command"
  defp who(_listed), do: "nobody signed in"

  defp where(%{application: nil}), do: "the whole platform"
  defp where(%{application: application, environment: nil}), do: application.name

  defp where(%{application: application, environment: environment}),
    do: "#{application.name} in #{environment.name}"
end

defmodule EhosWeb.MyActivityLive do
  @moduledoc """
  Shows what was done in the signed-in person's name (D-82): the rows of the audit record whose
  actor is them or one of their agents, allowed and refused, newest first, in pages: the Activity
  tab of their account (D-223). It needs no
  capability: it shows only what is the viewer's, and never a row where someone else acted on
  them.
  """

  use EhosWeb, :live_view

  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents
  import EhosWeb.AuditComponents

  alias Ehos.Principals

  @page 100

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.account_frame object={@object} email={@current_scope.person.email} active="activity" />

      <.table_card id="my-activity" title="Audit record" count={@count}>
        <:description>
          EHOS records each decision about an action by you or by your agents, allowed or refused. The newest is first.
          <.docs_link path="architecture/evidence/what-is-recorded.md">What gets recorded</.docs_link>
        </:description>
        <:empty>
          No decisions. A decision shows here when you or your agents act in EHOS.
        </:empty>
        <:foot :if={@before}>
          <.button id="older" phx-click="older">Show older decisions</.button>
        </:foot>
        <.audit_table id="my-activity-list" rows={@streams.events}>
          <:empty>No decisions.</:empty>
        </.audit_table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(before: nil, count: 0, page_title: "Activity")
     |> stream(:events, [], dom_id: &dom_id/1)
     |> page(nil)}
  end

  @impl true
  def handle_event("older", _params, socket), do: {:noreply, page(socket, socket.assigns.before)}

  # A page, and where the next one starts: none after a page shorter than a full one.
  defp page(socket, before) do
    events =
      Principals.list_own_events(socket.assigns.current_scope, limit: @page, before: before)

    next =
      case List.last(events) do
        %{event: event} when length(events) == @page -> {event.occurred_at, event.id}
        _last -> nil
      end

    socket
    |> stream(:events, events)
    |> assign(:before, next)
    |> update(:count, &(&1 + length(events)))
  end

  defp dom_id(listed), do: "my-activity-#{listed.event.id}"
end

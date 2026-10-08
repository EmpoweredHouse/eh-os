defmodule EhosWeb.MyActivityLive do
  @moduledoc """
  What was done in the signed-in person's name (D-82): the newest rows of the audit record whose
  actor is them or one of their agents, allowed and refused. It needs no capability: it shows only
  what is the viewer's, and never a row where someone else acted on them.
  """

  use EhosWeb, :live_view

  import EhosWeb.AuditComponents

  alias Ehos.Audit

  @limit 200

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        My activity
        <:subtitle>
          The newest {@limit} decisions made in your name or your agents', allowed and refused.
        </:subtitle>
      </.header>

      <.audit_table id="my-activity" rows={@streams.events} />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    events = Audit.list_own_events(socket.assigns.current_scope, limit: @limit)

    {:ok,
     socket
     |> assign(:limit, @limit)
     |> stream(:events, events, dom_id: &"my-activity-#{&1.event.id}")}
  end
end

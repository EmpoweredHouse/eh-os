defmodule EhosWeb.AuditLive do
  @moduledoc """
  Shows the audit record (D-39): the newest decisions the platform made, allowed and refused,
  inside the scopes where the viewer holds `ehos.audit.read`. Someone who holds it at the platform
  sees every row; someone who holds it for one application sees that application's.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.audit.read", scope: :anywhere

  import EhosWeb.AuditComponents

  alias Ehos.Principals

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Audit record
        <:subtitle>
          This page lists the newest {@limit} decisions of EHOS where you can read the audit
          record. Each row shows who asked, what EHOS decided and, for a refusal, the reason. EHOS
          records a read only when it refuses the read, but it records each read of logs. EHOS
          records some refusals that repeat fast as 1 row a minute, with a count. The linked page
          lists what EHOS does not record.
          <.docs_link path="architecture/evidence/what-is-recorded.md">What gets recorded</.docs_link>
        </:subtitle>
      </.header>

      <.audit_table id="audit-events" rows={@streams.events}>
        <:empty>
          No decisions. A decision shows here when EHOS allows or refuses an action where you can
          read the audit record.
        </:empty>
      </.audit_table>
    </Layouts.app>
    """
  end

  @limit 200

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only someone who reads the record somewhere this far.
    {:ok, events} = Principals.list_audit_events(socket.assigns.current_scope, limit: @limit)

    {:ok,
     socket
     |> assign(:limit, @limit)
     |> stream(:events, events, dom_id: &"audit-events-#{&1.event.id}")}
  end
end

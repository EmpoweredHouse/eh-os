defmodule EhosWeb.AuditLive do
  @moduledoc """
  The audit record (D-39): the newest decisions the platform made, allowed and refused, inside the
  scopes where the viewer holds `ehos.audit.read`. Someone who holds it at the platform sees every
  row; someone who holds it for one application sees that application's.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.audit.read", scope: :anywhere

  import EhosWeb.AuditComponents

  alias Ehos.Audit

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Audit record
        <:subtitle>
          The newest {@limit} decisions within your scope, allowed and refused: who asked, or EHOS
          itself, what was decided and, for a refusal, why. Reads are recorded when refused, and
          reading logs either way; a flood of one refusal is counted in a row a minute. The linked
          page says what is left out.
          <.docs_link path="architecture/evidence/what-is-recorded.md">What gets recorded</.docs_link>
        </:subtitle>
      </.header>

      <.audit_table id="audit-events" rows={@streams.events}>
        <:empty>No decision within your scope is recorded yet.</:empty>
      </.audit_table>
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
end

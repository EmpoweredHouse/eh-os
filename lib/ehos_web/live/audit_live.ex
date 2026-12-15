defmodule EhosWeb.AuditLive do
  @moduledoc """
  The installation's tab Audit (D-223), at `/installation/audit`. It shows the audit record (D-39):
  the newest decisions the platform made, allowed and refused, inside the scopes where the viewer
  holds `ehos.audit.read`. Someone who holds it at the platform sees every row; someone who holds it
  for one application sees that application's.

  Two selects in the head of the card narrow the rows to a place, an application or an
  environment, and to a decision. Both are in the address: `?where=application:<name>` or
  `?where=environment:<name>`, and `?outcome=refused` or `allowed`. A place the viewer cannot
  choose, or a value the page does not know, is left out, as when it is not given. The newest
  200 rows that match show.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.audit.read", scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.AuditComponents
  import EhosWeb.InstallationComponents

  alias Ehos.Principals

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="audit" />

      <.table_card id="audit-events" title="Audit record" count={@count}>
        <:description>
          {shown(@count, @more?, @outcome, @where)} Each row shows who asked, what EHOS decided and, for a
          refusal, the reason. EHOS records a read only when it refuses the read, but it records
          each read of logs. EHOS records some refusals that repeat fast as 1 row a minute, with a
          count.
          <.docs_link path="architecture/evidence/what-is-recorded.md">What gets recorded</.docs_link>
        </:description>
        <:actions>
          <.form
            for={%{}}
            id="audit-filters"
            phx-change="filter_audit"
            class="flex items-center gap-2"
          >
            <label for="where-select" class="sr-only">Place</label>
            <select id="where-select" name="where" class="select select-sm">
              <option value="" selected={is_nil(@where)}>The whole installation</option>
              <optgroup
                :for={{kind, label} <- [application: "Applications", environment: "Environments"]}
                :if={Enum.any?(@places, &match?({^kind, _name}, &1))}
                label={label}
              >
                <option
                  :for={{^kind, name} = place <- @places}
                  value={place_param(place)}
                  selected={@where == place}
                >
                  {name}
                </option>
              </optgroup>
            </select>
            <label for="outcome-select" class="sr-only">Decision</label>
            <select id="outcome-select" name="outcome" class="select select-sm">
              <option
                :for={{param, outcome, label} <- outcomes()}
                value={param}
                selected={@outcome == outcome}
              >
                {label}
              </option>
            </select>
          </.form>
        </:actions>
        <:empty>
          <span id="no-audit-events">
            <%= if is_nil(@where) and is_nil(@outcome) do %>
              No decisions. A decision shows here when EHOS allows or refuses an action where you
              can read the audit record.
            <% else %>
              No decisions match. Choose another place or decision to see more rows.
            <% end %>
          </span>
        </:empty>
        <%!-- The card says why it is empty; the table has a row whenever it shows. --%>
        <.audit_table id="audit-table" rows={@streams.events}>
          <:empty>No decisions.</:empty>
        </.audit_table>
      </.table_card>
    </Layouts.app>
    """
  end

  @limit 200

  @outcomes [
    {"", nil, "Allowed and refused"},
    {"refused", :refused, "Refused only"},
    {"allowed", :allowed, "Allowed only"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    places = Principals.audit_places(socket.assigns.current_scope)
    {:ok, assign(socket, :places, places)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    where = Enum.find(socket.assigns.places, &(place_param(&1) == params["where"]))

    outcome =
      Enum.find_value(@outcomes, fn {param, outcome, _label} ->
        param == params["outcome"] && outcome
      end)

    # One row more than the page shows tells whether older ones remain.
    socket.assigns.current_scope
    |> Principals.list_audit_events(limit: @limit + 1, where: where, outcome: outcome)
    |> listed(assign(socket, where: where, outcome: outcome))
  end

  defp listed({:ok, events}, socket) do
    {shown, older} = Enum.split(events, @limit)

    {:noreply,
     socket
     |> assign(count: length(shown), more?: older != [])
     |> stream(:events, shown, dom_id: &"audit-events-#{&1.event.id}", reset: true)}
  end

  # The viewer's last right to read the record went while the page was open: a patch reads it
  # again, and refuses them as EhosWeb.Authorize does at mount, recorded and with the reason.
  defp listed({:error, :forbidden}, socket) do
    {:halt, socket} = EhosWeb.Authorize.refuse(socket, __capability__())
    {:noreply, socket}
  end

  @impl true
  def handle_event("filter_audit", params, socket) do
    query =
      for key <- ["where", "outcome"],
          value = params[key],
          is_binary(value) and value != "",
          do: {key, value}

    {:noreply, push_patch(socket, to: ~p"/installation/audit?#{query}")}
  end

  defp outcomes, do: @outcomes

  defp place_param({kind, name}), do: "#{kind}:#{name}"

  defp shown(0, _more?, outcome, where),
    do: "#{String.capitalize(decisions(outcome, 2))} #{place(where)}."

  defp shown(count, true, outcome, where),
    do:
      "The newest #{count} #{decisions(outcome, count)} #{place(where)}. Older ones stay in the record."

  defp shown(1, false, outcome, where), do: "1 #{decisions(outcome, 1)} #{place(where)}."

  defp shown(count, false, outcome, where),
    do: "#{count} #{decisions(outcome, count)} #{place(where)}, newest first."

  defp decisions(nil, count), do: plural(count, "decision")
  defp decisions(:refused, count), do: plural(count, "refusal")
  defp decisions(:allowed, count), do: "allowed " <> plural(count, "decision")

  defp plural(1, noun), do: noun
  defp plural(_count, noun), do: noun <> "s"

  defp place(nil), do: "where you can read the audit record"
  defp place({:application, name}), do: "in the application #{name}"
  defp place({:environment, name}), do: "in the environment #{name}"
end

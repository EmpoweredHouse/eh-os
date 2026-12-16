defmodule EhosWeb.ResourceLive do
  @moduledoc """
  A page under the installation's tab Resources (D-223), at `/installation/resources/:name`, with a
  switcher to the other resources. It shows one resource (D-54): where it is, its version and class,
  and the environments and applications bound to it. For a database outside the installation
  (D-170), also what EHOS does not take on there, what the last check found, line by line, and each
  schema's two groups: their members, as the check last read them, only to a person who holds
  `ehos.resource.manage` (`Ehos.Resources.show/2` leaves them out for anyone else).

  Whoever may see the Resources page may see it. The page has no button that asks for a check: the
  governance plane only reads an `EhosResource`, and the operator checks each hour and when the
  chart's entry changes.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.InstallationComponents
  import EhosWeb.ResourceComponents

  alias Ehos.Resources
  alias EhosWeb.ApplicationLive.Format

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame
        object={@object}
        active="resources"
        title={@resource.name}
        back={{"All resources", ~p"/installation/resources"}}
        switcher={switcher(@siblings, @resource)}
      />

      <p id="resource-summary" class="text-sm">
        {provider(@resource)}. PostgreSQL {@resource.version}.
        <span :if={@resource.serves}>
          It serves {EhosWeb.ResourcesLive.serves(@resource.serves)}.
        </span>
      </p>

      <div class="space-y-6">
        <.notice :if={not @resource.listed} id="resource-not-listed">
          The chart no longer lists this resource. EHOS keeps it for the resource bindings that name
          it, and refuses a new resource binding to it.
        </.notice>

        <.section :if={outside?(@resource)} id="resource-outside" title="Outside the installation">
          <:description>
            What EHOS does on this database, and what the administrator of the database does.
          </:description>
          <.list>
            <:item title="Address">
              <span id="resource-address" class="font-mono">{address(@resource)}</span>
            </:item>
            <:item title="Backups">
              <span id="resource-backups">
                EHOS takes no backup of this database and does not restore it. Backups and restore
                are its provider's and the administrator's.
              </span>
            </:item>
            <:item title="Access to the data">
              <span id="resource-access">
                EHOS does not decide or record who reaches the data of this database, and opens no
                data session there. The administrator of the database gives a person a way in,
                through its provider, as a member of one group of a schema below.
              </span>
            </:item>
          </.list>
        </.section>

        <.table_card
          :if={@check}
          id="resource-check"
          title="Check"
          count={length(@check.lines)}
        >
          <:description>
            What the last check of the database found. The operator checks it every hour, and when
            its entry in the chart changes. EHOS refuses a deployment to it unless the check passes.
          </:description>
          <:notice>
            <p class="flex flex-wrap items-center gap-2 text-sm">
              <.check_badge id="resource-check-state" check={@check} />
              <span id="resource-check-message">{@check.message}</span>
              <span :if={@check.checked_at} id="resource-checked-at" class="eh-record">
                {Format.at(@check.checked_at)}
              </span>
            </p>
          </:notice>
          <:empty>
            <span id="no-check-lines">
              No lines yet. The lines show here once the operator has checked the database.
            </span>
          </:empty>
          <.table id="resource-check-lines" rows={@check.lines} row_id={&"check-line-#{&1.name}"}>
            <:col :let={line} label="Line">{line(line.name)}</:col>
            <:col :let={line} label="Result">
              <.badge kind={if(line.passed, do: :neutral, else: :error)}>
                {if(line.passed, do: "Passed", else: "Failed")}
              </.badge>
            </:col>
            <:col :let={line} label="What it found">{line.message}</:col>
          </.table>
        </.table_card>

        <.table_card
          :if={@check}
          id="resource-groups"
          title="Groups of the schemas"
          count={length(@check.groups)}
        >
          <:description>
            Each schema on this database has a group that reads and a group that writes. The
            administrator of the database makes a person's own role a member of one of them. The
            members are as the last check read them.
          </:description>
          <:empty>
            <span id="no-groups">
              No groups. A schema's groups show here once an application is deployed on this
              database and the operator has checked it again.
            </span>
          </:empty>
          <:foot :if={@check.groups_omitted > 0}>
            <span id="groups-omitted">{@check.groups_omitted} more groups are not listed.</span>
          </:foot>
          <.table id="resource-group-list" rows={@check.groups} row_id={&"group-#{&1.name}"}>
            <:col :let={group} label="Group"><span class="font-mono">{group.name}</span></:col>
            <:col :let={group} label="Members">{group.members}</:col>
            <:col :let={group} label="Who">
              <span :if={is_nil(group.listed)} id={"group-#{group.name}-hidden"}>
                Only a person who manages resources sees the members.
              </span>
              <span
                :if={is_list(group.listed)}
                id={"group-#{group.name}-members"}
                class="font-mono text-xs"
              >
                {Enum.map_join(group.listed, ", ", & &1.role)}
              </span>
            </:col>
          </.table>
        </.table_card>

        <.table_card id="resource-bindings" title="Resource bindings" count={@binding_count}>
          <:description>
            The environments that use this resource as their default, and the applications that
            have it as their own there.
          </:description>
          <:empty>
            <span id="no-resource-bindings">
              No resource bindings. A resource binding shows here when a person binds this
              resource in an environment.
            </span>
          </:empty>
          <.table id="resource-binding-list" rows={@streams.bindings}>
            <:col :let={{_id, binding}} label="Environment">
              <.link
                navigate={~p"/installation/environments/#{binding.environment.name}"}
                class="font-mono"
              >
                {binding.environment.name}
              </.link>
            </:col>
            <:col :let={{_id, binding}} label="Application">
              <span :if={binding.application} class="font-mono">{binding.application.name}</span>
              <span :if={is_nil(binding.application)}>The default of the environment</span>
            </:col>
            <:col :let={{_id, binding}} label="Schema">
              <span class="font-mono">{binding.schema}</span>
            </:col>
          </.table>
        </.table_card>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Resources.show(socket.assigns.current_scope, name) do
      {:ok, shown} ->
        {:ok,
         socket
         |> assign(:page_title, "#{shown.resource.name} · #{Ehos.Installation.display_name()}")
         |> assign(
           resource: shown.resource,
           check: shown.check,
           binding_count: length(shown.bindings),
           siblings: Resources.list_resources()
         )
         |> stream_configure(:bindings, dom_id: &"bound-#{&1.id}")
         |> stream(:bindings, shown.bindings)}

      {:error, _not_found_or_forbidden} ->
        {:ok,
         socket
         |> put_flash(:error, "That resource is not registered.")
         |> push_navigate(to: ~p"/installation/resources")}
    end
  end

  # The other resources, production first, each with its class as its state.
  defp switcher(siblings, resource) do
    sections =
      for {label, serves} <- [
            {"Production", :production},
            {"Non-production", :non_production},
            {"Not classified", nil}
          ],
          items = for(sibling <- siblings, sibling.serves == serves, do: item(sibling)),
          items != [],
          do: {label, items}

    %{
      sections: sections,
      current: resource.name,
      all: {"All resources", ~p"/installation/resources"}
    }
  end

  defp item(resource),
    do: %{
      id: resource.name,
      label: resource.name,
      to: ~p"/installation/resources/#{resource.name}"
    }
end

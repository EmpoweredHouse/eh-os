defmodule EhosWeb.ApplicationLive.Roles do
  @moduledoc """
  Shows the tab Access of an application's page (`EhosWeb.ApplicationLive`): for each
  environment, the version of the manifest in force there, how it came there, and whether the
  deployment in force carries it; then each version, newest first, with what changed from the one
  before it and its roles.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format, only: [at: 1]
  import EhosWeb.CapabilityComponents

  alias Ehos.Applications.ManifestVersion

  attr :application, :map, required: true
  attr :streams, :map, required: true, doc: "the page's streams `environments` and `versions`"

  attr :counts, :map,
    required: true,
    doc: "the rows of each stream, as `%{environments, versions}`"

  attr :bindings?, :boolean, default: false, doc: "whether the reader may open the role bindings"

  @doc """
  The tab Access: the roles in force in each environment, from the stream `environments`, and all
  versions of the roles, from the stream `versions` (`Ehos.Deployments.application_overview/2`).
  """
  @spec roles(map()) :: Phoenix.LiveView.Rendered.t()
  def roles(assigns) do
    ~H"""
    <div
      id="versions-tab"
      class="space-y-8"
    >
      <p :if={@application.kind == :application} id="roles-explained" class="text-sm">
        A role is a set of capabilities that a person gets through a role binding. The roles of {@application.name} come from its application manifest. A deployment puts its manifest
        in force in its environment.
      </p>
      <%!-- D-175: a utility service offers no role; its versions are still kept. --%>
      <p :if={@application.kind == :service} id="roles-explained" class="text-sm">
        {@application.name} is a utility service. It has no contract, so its manifest offers no
        role and no capability, and no person gets a role of it. EHOS keeps each version of its
        manifest. A deployment puts its manifest in force in its environment.
      </p>

      <.table_card
        id="roles-in-force"
        title={
          if(@application.kind == :service,
            do: "Versions in force in each environment",
            else: "Roles in force in each environment"
          )
        }
        count={@counts.environments}
      >
        <:description>
          <%= if @application.kind == :application do %>
            If a person gets a refusal, find the version in force in their environment. Then compare
            the capabilities of their role in that version with what the application asks for.
          <% else %>
            The version of the manifest that a deployment put in force in each environment.
          <% end %>
        </:description>
        <:actions :if={@bindings?}>
          <.link id="access-role-bindings" navigate={~p"/bindings"} class="btn btn-secondary btn-sm">
            Role bindings
          </.link>
        </:actions>
        <:empty>
          <span id="no-environments">
            No environments. An environment shows here when a person who manages environments
            creates it on the Environments page.
          </span>
        </:empty>
        <.table id="environments" rows={@streams.environments}>
          <:col :let={{_id, row}} label="Environment">
            <span class="whitespace-nowrap">
              {row.environment.name}
              <span class="text-fg-tertiary">({row.environment.type})</span>
            </span>
          </:col>
          <:col :let={{_id, row}} label="In force">
            <.in_force row={row} application={@application} />
          </:col>
          <:col :let={{_id, row}} label="Deployed">
            <.deployed row={row} application={@application} />
          </:col>
        </.table>
      </.table_card>

      <.table_card
        id="all-versions"
        title={
          if(@application.kind == :service, do: "All versions", else: "All versions of the roles")
        }
        count={@counts.versions}
      >
        <:description>
          <span id="versions-explained">
            EHOS keeps each version that {@application.name} submitted, newest first. Each row
            shows what changed from the version before it.
          </span>
        </:description>
        <:empty>
          No versions. A version shows here when {@application.name} is deployed, or when a
          person submits its manifest with <code>ehosctl apps register</code>.
        </:empty>
        <.table id="versions" rows={@streams.versions}>
          <%!-- The digest is shortened as everywhere on the page; the whole of it is its title. --%>
          <:col :let={{_id, row}} label="Version">
            <span class="eh-record whitespace-nowrap" title={row.version.digest}>
              {short(row.version)}
            </span>
            <span class="mt-1 flex flex-wrap gap-1">
              <.badge :if={row.latest} class="version-latest">latest</.badge>
              <.badge
                :if={row.in_force_in != []}
                kind={:accent}
                class="version-in-force"
                title={names(row.in_force_in)}
              >
                in force in {runs_in(row.in_force_in)}
              </.badge>
              <.badge
                :if={row.deployed_in != []}
                class="version-deployed"
                title={names(row.deployed_in)}
              >
                deployed in {runs_in(row.deployed_in)}
              </.badge>
            </span>
          </:col>
          <:col :let={{_id, row}} label="Submitted">
            <span class="eh-record whitespace-nowrap">{at(row.version.inserted_at)}</span>
            <span class="version-arrived mt-1 block text-xs text-fg-tertiary">
              {arrived(row.arrived)}
            </span>
          </:col>
          <:col :let={{_id, row}} label="Changes">
            <.version_changes changes={row.changes} />
          </:col>
          <%!-- #1209: the roles open in a row of their own under the version, the table's width. --%>
          <:col :let={{id, row}} label="Roles">
            <.detail_toggle for={id}>{roles_count(row.roles)}</.detail_toggle>
          </:col>
          <:detail :let={{_id, row}}>
            <div class="all-roles space-y-1.5">
              <.role :for={role <- row.roles} role={role} folded />
              <p class="pt-1.5 text-xs text-fg-tertiary">Hosts outside the installation:</p>
              <.host_list hosts={row.egress} />
            </div>
          </:detail>
        </.table>
      </.table_card>
    </div>
    """
  end

  # Where a version runs, short enough for a badge: the shared environments by name, and the
  # previews by their number, which can reach dozens. The badge's title names them all.
  defp runs_in(environments) do
    {previews, shared} = Enum.split_with(environments, &(&1.type == :ephemeral))

    [Enum.map_join(shared, ", ", & &1.name), previews_said(length(previews))]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" · ")
  end

  defp previews_said(0), do: ""
  defp previews_said(1), do: "1 preview"
  defp previews_said(count), do: "#{count} previews"

  defp names(environments), do: Enum.map_join(environments, ", ", & &1.name)

  # #1129: the version in force in an environment, since when, and how it came there: with a
  # deployment, which a promotion may have decided, or activated by hand before D-154.
  attr :row, :map, required: true
  attr :application, :map, required: true

  defp in_force(%{row: %{in_force: nil}} = assigns) do
    ~H"""
    <span class="in-force">none</span>
    <span class="mt-1 block text-xs text-fg-tertiary">
      A deployment puts its roles in force here.
    </span>
    """
  end

  defp in_force(assigns) do
    ~H"""
    <span class="in-force eh-record whitespace-nowrap" title={@row.in_force.digest}>
      {short(@row.in_force)}
    </span>
    <span
      class="put-in-force mt-1 block text-xs text-fg-tertiary"
      data-how={@row.put_in_force.how}
    >
      <%= case @row.put_in_force do %>
        <% %{how: :activation} = put -> %>
          Activated by hand{by(put.by)} on {at(put.at)}. The next deployment puts its own
          version in force.
        <% %{how: :deployment, deployment: %{} = deployment} = put -> %>
          With <.link
            patch={~p"/applications/#{@application.name}?#{[environment: @row.environment.name]}"}
            class="underline"
          >
            deployment {String.slice(deployment.id, 0, 8)}
          </.link>{if deployment.promotion,
            do: ", from a promotion"}{by(put.by)}, on {at(put.at)}.
        <% put -> %>
          Put in force{by(put.by)} on {at(put.at)}.
      <% end %>
    </span>
    """
  end

  # #1129: whether the deployment in force carries the version in force. When it does not, the
  # roles in force and the running code may disagree.
  attr :row, :map, required: true
  attr :application, :map, required: true

  defp deployed(%{row: %{deployed: nil}} = assigns) do
    ~H"""
    <span class="deployed" data-match="none">Nothing is deployed.</span>
    """
  end

  defp deployed(assigns) do
    assigns =
      assign(
        assigns,
        :match?,
        assigns.row.in_force != nil and
          assigns.row.in_force.id == assigns.row.deployed.manifest_version_id
      )

    ~H"""
    <span class="deployed block" data-match={to_string(@match?)}>
      <.badge :if={@match?}>same version</.badge>
      <.badge :if={not @match?} kind={:error}>other version</.badge>
      <span class="mt-1 block text-xs text-fg-tertiary">
        <.link
          patch={~p"/applications/#{@application.name}?#{[environment: @row.environment.name]}"}
          class="underline"
        >
          Deployment {String.slice(@row.deployed.id, 0, 8)}
        </.link>
        carries <span class="eh-record" title={@row.deployed.manifest_digest}>{short_digest(@row.deployed.manifest_digest)}</span>.
        <%= if not @match? do %>
          The roles in force and the running code can disagree.
        <% end %>
      </span>
    </span>
    """
  end

  # #1129: what a version changed from the one before it, as `Ehos.Applications.diff/2` finds it.
  attr :changes, :map, required: true

  defp version_changes(%{changes: nil} = assigns) do
    ~H"""
    <span class="version-changes" data-first>The first version.</span>
    """
  end

  defp version_changes(assigns) do
    ~H"""
    <ul class="version-changes space-y-1">
      <li :if={@changes.capabilities_added != []} class="capabilities-added">
        Capabilities added: {length(@changes.capabilities_added)}
      </li>
      <li :if={@changes.capabilities_removed != []} class="capabilities-removed">
        Capabilities removed: {length(@changes.capabilities_removed)}
      </li>
      <li :if={@changes.roles_added != []} class="roles-added">
        Roles added:
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(@changes.roles_added, ", ")}</span>
      </li>
      <li :if={@changes.roles_removed != []} class="roles-removed">
        Roles removed:
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(@changes.roles_removed, ", ")}</span>
      </li>
      <li :for={{role, names} <- @changes.roles_grown} class="role-grown" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span> gains {capabilities_count(names)}
      </li>
      <li :for={{role, names} <- @changes.roles_shrunk} class="role-shrunk" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span> loses {capabilities_count(names)}
      </li>
      <li :for={{role, granted} <- @changes.grants_widened} class="grant-widened" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span>
        may now grant <span class="font-mono text-[12.5px] text-fg">{Enum.join(granted, ", ")}</span>
      </li>
      <li :for={{role, granted} <- @changes.grants_narrowed} class="grant-narrowed" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span>
        may no longer grant
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(granted, ", ")}</span>
      </li>
      <li :if={@changes.egress_added != []} class="egress-added">
        Hosts added: <.host_list hosts={@changes.egress_added} />
      </li>
      <li :if={@changes.egress_removed != []} class="egress-removed">
        Hosts removed: <.host_list hosts={@changes.egress_removed} />
      </li>
      <li :if={@changes.publications_added != []} class="publications-added">
        Events published added: <.host_list hosts={@changes.publications_added} />
      </li>
      <li :if={@changes.publications_removed != []} class="publications-removed">
        Events published removed: <.host_list hosts={@changes.publications_removed} />
      </li>
      <li :for={change <- @changes.publications_changed} class="publication-changed">
        Event published that changes:
        <span class="font-mono text-[12.5px] text-fg">{change.name}</span>
      </li>
      <li :if={@changes.subscriptions_added != []} class="subscriptions-added">
        Events subscribed to added: <.host_list hosts={@changes.subscriptions_added} />
      </li>
      <li :if={@changes.subscriptions_removed != []} class="subscriptions-removed">
        Events subscribed to removed: <.host_list hosts={@changes.subscriptions_removed} />
      </li>
      <li :if={Enum.all?(@changes, fn {_key, changed} -> changed == [] end)} class="unchanged">
        This version adds or removes no role, capability, grant rule, host outside the
        installation or event. No role gains or loses a capability. A label, a kind or the principals of a
        capability can still change. <code>ehosctl apps review</code> shows these changes.
      </li>
    </ul>
    """
  end

  defp capabilities_count([_one]), do: "1 capability"
  defp capabilities_count(names), do: "#{length(names)} capabilities"

  defp roles_count([_one]), do: "1 role"
  defp roles_count(roles), do: "#{length(roles)} roles"

  defp by(nil), do: ""
  defp by(label), do: " by #{label}"

  defp arrived(%{how: :deployment, environment: nil}), do: "With a deployment."

  defp arrived(%{how: :deployment, environment: environment, by: by}),
    do: "With a deployment to #{environment}#{by(by)}."

  defp arrived(%{how: :submitted, by: by}), do: "Submitted on its own#{by(by)}."

  defp short(%ManifestVersion{digest: digest}), do: short_digest(digest)

  defp short_digest("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
end

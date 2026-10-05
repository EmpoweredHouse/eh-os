defmodule EhosWeb.CapabilityComponents do
  @moduledoc """
  How an application's capability is shown wherever a role that holds it is reviewed or bound: the
  label its manifest gives the person who binds it (docs/manifest.md), whether it is a command, a
  query or a recording (D-73), and its name, small, as the record. A label is isolated in `<bdi>`,
  so right-to-left text in it does not reorder what is around it (D-75).
  """

  use Phoenix.Component

  alias EhosWeb.CoreComponents

  @doc """
  One capability. Without a description, which a capability no version describes would lack, it is
  shown by its name.
  """
  attr :name, :string, required: true

  attr :described, :map,
    default: nil,
    doc: "the capability as `Ehos.Applications.capabilities/1` describes it"

  def capability(assigns) do
    ~H"""
    <span
      class="capability inline-flex flex-wrap items-baseline gap-x-1.5"
      data-capability={@name}
    >
      <%= if @described do %>
        <bdi class="text-fg">{@described.label}</bdi>
        <CoreComponents.badge class="capability-kind" data-kind={@described.kind}>
          {@described.kind}
        </CoreComponents.badge>
        <span class="font-mono text-[11px] text-fg-tertiary">{@name}</span>
      <% else %>
        <span class="font-mono text-[12.5px] text-fg">{@name}</span>
      <% end %>
    </span>
    """
  end

  @doc "Several capabilities, one to a line, or \"none\"."
  attr :names, :list, required: true
  attr :capabilities, :map, required: true, doc: "descriptions by name, which may lack some"

  def capability_list(assigns) do
    ~H"""
    <%= if @names == [] do %>
      none
    <% else %>
      <span :for={name <- @names} class="block">
        <.capability name={name} described={@capabilities[name]} />
      </span>
    <% end %>
    """
  end

  @doc """
  Roles whose capabilities change, as `Ehos.Applications.diff/2` gives them: each role, the verb,
  and the capabilities it gains or loses. Without any, "none".
  """
  attr :changes, :list, required: true, doc: "pairs of a role and the capabilities that change"
  attr :verb, :string, required: true
  attr :capabilities, :map, required: true

  def role_changes(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={{role, names} <- @changes}
        class="role-change mt-1.5 block first:mt-0"
        data-role={role}
      >
        <span class="font-mono text-[12.5px] text-fg">{role}</span> {@verb}
        <.capability_list names={names} capabilities={@capabilities} />
      </span>
    <% end %>
    """
  end

  @doc "A role: its label, its name small, and each capability it grants, one to a line."
  attr :role, :map,
    required: true,
    doc: "a role as `Ehos.Applications.described_roles/1` gives it"

  attr :class, :any, default: nil

  def role(assigns) do
    ~H"""
    <div class={["role", @class]} data-role={@role.name}>
      <bdi class="text-fg">{@role.label}</bdi>
      <span class="font-mono text-[11px] text-fg-tertiary">{@role.name}</span>
      <span :for={capability <- @role.capabilities} class="block pl-4">
        <.capability name={capability.name} described={capability} />
      </span>
    </div>
    """
  end

  @doc "Several roles, each as `role/1` shows it, or \"none\"."
  attr :roles, :list, required: true

  def role_list(assigns) do
    ~H"""
    <%= if @roles == [] do %>
      none
    <% else %>
      <.role :for={role <- @roles} role={role} class="mb-2 last:mb-0" />
    <% end %>
    """
  end

  @doc """
  Capabilities and roles whose label, kind or principals changed under the same name, which a diff of names
  does not show, as `Ehos.Applications.described_diff/2` gives them. Without any, "none".
  """
  attr :changes, :list, required: true

  def redescribed(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={change <- @changes}
        class="redescribed mt-1.5 block first:mt-0"
        data-name={change.name}
      >
        <span class="font-mono text-[12.5px] text-fg">{change.name}</span>:
        <%!-- A change of principals alone says only that; the label stays as it reads. --%>
        <%= if {change.from.label, change.from[:kind]} != {change.to.label, change.to[:kind]} do %>
          <bdi class="was">{change.from.label}</bdi>
          <CoreComponents.badge
            :if={change.from[:kind]}
            class="was-kind"
            data-kind={change.from[:kind]}
          >
            {change.from[:kind]}
          </CoreComponents.badge>
          becomes <bdi class="now text-fg">{change.to.label}</bdi>
          <CoreComponents.badge :if={change.to[:kind]} class="now-kind" data-kind={change.to[:kind]}>
            {change.to[:kind]}
          </CoreComponents.badge>
        <% else %>
          <bdi class="text-fg">{change.to.label}</bdi>
        <% end %>
        <span :if={change.from[:principals] != change.to[:principals]} class="principals block pl-4">
          used by <span class="was-principals font-mono text-[12.5px]">{principals(change.from)}</span>,
          then by
          <span class="now-principals font-mono text-[12.5px] text-fg">{principals(change.to)}</span>
        </span>
      </span>
    <% end %>
    """
  end

  defp principals(description), do: Enum.join(description[:principals] || [], ", ")
end

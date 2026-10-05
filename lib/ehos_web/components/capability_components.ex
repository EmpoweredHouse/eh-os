defmodule EhosWeb.CapabilityComponents do
  @moduledoc """
  How an application's capability is shown wherever a role that holds it is reviewed or bound: the
  label its manifest gives the person who binds it (docs/manifest.md), whether it is a command, a
  query or a recording (D-73), and its name, small, as the record.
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
        <span class="text-fg">{@described.label}</span>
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
end

defmodule EhosWeb.BindingComponents do
  @moduledoc """
  How a role binding is shown, on the bindings page and on a person's own roles (D-31, D-32).
  """

  use Phoenix.Component

  alias Phoenix.LiveView.JS

  @doc "The binding's scope: the whole platform, one application, or one in one environment."
  attr :binding, :map, required: true, doc: "a role binding with its application and environment"

  def binding_scope(assigns) do
    ~H"""
    <%= cond do %>
      <% is_nil(@binding.application) -> %>
        the whole platform
      <% is_nil(@binding.environment) -> %>
        {@binding.application.name}
      <% true -> %>
        {@binding.application.name} in {@binding.environment.name}
    <% end %>
    """
  end

  @doc """
  The binding's role, marked when the version in force no longer has it: the binding stays and
  grants nothing (D-32). An agent's binding is also marked when it grants something its owner does
  not hold there, which the agent then does not hold either (D-47).
  """
  attr :listed, :map, required: true

  def binding_role(assigns) do
    ~H"""
    <span class="font-mono text-[12.5px] text-fg">{@listed.binding.role}</span>
    <EhosWeb.CoreComponents.badge
      :if={@listed.gone?}
      kind={:error}
      class="role-gone ml-1.5"
      title="The version in force no longer has this role. The binding grants nothing."
    >
      role gone
    </EhosWeb.CoreComponents.badge>
    <EhosWeb.CoreComponents.badge
      :if={@listed.beyond_owner?}
      kind={:error}
      class="beyond-owner ml-1.5"
      title="Its owner no longer holds everything this role grants here. The agent holds only what its owner does."
    >
      beyond its owner
    </EhosWeb.CoreComponents.badge>
    """
  end

  @doc """
  Choosing the role to bind (#295): a field that opens a list of the roles the binder may bind,
  grouped as the platform's and each application's, each row its title and what it grants.
  Picking one sends `choose_role` with its key and keeps its name in `binding[role]` and its key in
  `binding[role_key]`, so a form recovered after a reconnect picks it again.
  """
  attr :id, :string, required: true
  attr :groups, :list, required: true, doc: "`{group, [%{key, name, title, subtitle}]}`"
  attr :chosen, :map, default: nil

  def role_picker(assigns) do
    assigns = assign(assigns, list: "#{assigns.id}-list", label: "#{assigns.id}-label")

    ~H"""
    <div
      id={@id}
      class="fieldset mb-2 relative"
      phx-click-away={hide_list(@id)}
      phx-window-keydown={hide_list(@id)}
      phx-key="Escape"
    >
      <span id={@label} class="label mb-1">Role</span>
      <button
        type="button"
        id={"#{@id}-button"}
        aria-haspopup="listbox"
        aria-expanded="false"
        aria-controls={@list}
        aria-labelledby={"#{@label} #{@id}-button"}
        phx-click={
          JS.toggle(to: "##{@list}")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{@id}-button")
        }
        class="input w-full h-auto min-h-10 py-1.5 text-left flex flex-col items-start justify-center"
      >
        <%= if @chosen do %>
          <span class="text-fg">{@chosen.title}</span>
          <span class="text-[11px] text-fg-tertiary">{@chosen.subtitle}</span>
        <% else %>
          <span class="text-fg-tertiary">Choose a role</span>
        <% end %>
      </button>
      <input type="hidden" id={"#{@id}-name"} name="binding[role]" value={@chosen && @chosen.name} />
      <input type="hidden" id={"#{@id}-key"} name="binding[role_key]" value={@chosen && @chosen.key} />
      <div
        id={@list}
        role="listbox"
        aria-labelledby={@label}
        class="hidden absolute top-full left-0 right-0 z-10 mt-1 max-h-96 overflow-auto rounded-box border border-line-faint bg-surface-1 p-1 shadow"
      >
        <div
          :for={{group, roles} <- @groups}
          role="group"
          aria-labelledby={"#{@id}-group-#{group}"}
          class="py-1"
        >
          <h3 id={"#{@id}-group-#{group}"} class="eh-eyebrow px-3 py-1">{group}</h3>
          <button
            :for={role <- roles}
            type="button"
            role="option"
            id={"#{@id}-option-#{role.key}"}
            aria-selected={to_string(@chosen != nil and @chosen.key == role.key)}
            phx-click={JS.push("choose_role", value: %{role: role.key}) |> hide_list(@id)}
            class="block w-full text-left rounded px-3 py-2 hover:bg-surface-2 focus:bg-surface-2"
          >
            <span class="block text-sm text-fg">{role.title}</span>
            <span class="block text-[11px] text-fg-tertiary line-clamp-2" title={role.subtitle}>
              {role.subtitle}
            </span>
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp hide_list(js \\ %JS{}, id) do
    js
    |> JS.hide(to: "##{id}-list")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "##{id}-button")
  end
end

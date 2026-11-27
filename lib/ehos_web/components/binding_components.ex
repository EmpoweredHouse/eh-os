defmodule EhosWeb.BindingComponents do
  @moduledoc """
  Shows a role binding, on the bindings page and on a person's own roles (D-31, D-32).
  """

  use Phoenix.Component

  alias Ehos.Environments.Environment
  alias Ehos.RoleBindings
  alias EhosWeb.ApplicationLive.Format

  @doc "The binding's scope: the whole platform, one application, or one in one environment."
  attr :binding, :map, required: true, doc: "a role binding with its application and environment"

  @spec binding_scope(map()) :: Phoenix.LiveView.Rendered.t()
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
  not hold there, which the agent then does not hold either (D-47). One a person made through their
  application under their role's rule says so, who made it, through which application and under
  which rule (D-112). One an environment template's role entry made names the template and who
  set the entry, and says it is no rule to grant by (D-161).

  A role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment shows
  when it ends and why it was given; past its end, or with no end, that it grants nothing (D-203).
  """
  attr :listed, :map, required: true

  attr :mine?, :boolean,
    default: false,
    doc: "whether the reader holds it, and so is told who can give it an end"

  @spec binding_role(map()) :: Phoenix.LiveView.Rendered.t()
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
    <span
      :if={@listed.grant}
      class="granted block text-[12.5px] text-fg-tertiary"
      data-rule={@listed.grant.rule}
    >
      {"granted by #{@listed.granted_by} through #{@listed.grant.through}, under the rule of"}
      <span class="font-mono">{@listed.grant.rule}</span>
    </span>
    <span
      :if={@listed.from_template}
      class="from-template block text-[12.5px] text-fg-tertiary"
      data-template={@listed.from_template}
    >
      {"from the environment template #{@listed.from_template}#{if @listed.granted_by, do: ", set by #{@listed.granted_by}"}. It gives no right to grant roles through the application."}
    </span>
    <span
      :if={ends(@listed.binding) != :never}
      id={"binding-ends-#{@listed.binding.id}"}
      class="binding-ends block text-[12.5px] text-fg-tertiary"
    >
      <%= case ends(@listed.binding) do %>
        <% {:ends, at} -> %>
          Ends {Format.at(at)}.
        <% {:ended, at} -> %>
          Ended {Format.at(at)}. It grants nothing. EHOS removes it within a minute.
        <% :no_end -> %>
          It has no end, so it grants nothing.{if @mine?,
            do: " A person who manages role bindings here can give it an end.",
            else: " Extend it to give it an end and a reason."}
      <% end %>
      <span :if={@listed.binding.reason} class="binding-reason block">
        Reason: {@listed.binding.reason}
      </span>
    </span>
    """
  end

  @doc """
  When a role binding ends (D-203): `:never` for one that has no end and needs none, `:no_end` for
  a data role's in a production environment that has none and so grants nothing, and otherwise
  its end, `:ended` once it has passed. Its environment must be preloaded.
  """
  @spec ends(Ehos.Authority.RoleBinding.t()) ::
          :never | :no_end | {:ends, DateTime.t()} | {:ended, DateTime.t()}
  def ends(%{expires_at: nil, environment: %Environment{} = environment} = binding) do
    if RoleBindings.expiring?(binding.role, environment), do: :no_end, else: :never
  end

  def ends(%{expires_at: nil}), do: :never

  def ends(%{expires_at: at}) do
    # As Ehos.Authority.unended/0 reads it: an end in the current second has passed.
    if DateTime.compare(at, DateTime.utc_now(:second)) == :gt, do: {:ends, at}, else: {:ended, at}
  end
end

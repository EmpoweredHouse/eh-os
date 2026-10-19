defmodule EhosWeb.BindingsLive do
  @moduledoc """
  Role bindings, and binding them, at `?new` in the list's place, and unbinding them (D-31), for
  whoever holds `ehos.role_binding.manage` somewhere. Each sees the bindings inside the scopes they
  manage, and may bind only there.

  A platform role is bound only by someone who holds every capability it grants in that scope; an
  application role only in one environment, as the version in force there declares it (D-32); an
  agent never beyond its owner (FM-18). `Ehos.RoleBindings` decides, and the page says why it
  refused.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.role_binding.manage", scope: :anywhere

  import EhosWeb.BindingComponents
  import EhosDesign.Components, only: [picker: 1]
  import EhosWeb.CapabilityComponents

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.RoleBindings

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header :if={not @binding?}>
        Role bindings
        <:subtitle>
          Who holds which role, and where. What a person or an agent may do is never a property of
          theirs: it is a role bound to them, a platform role at the whole platform, at an
          application or in one of its environments, an application's role in one of its
          environments, and it ends when the binding is removed.
          <.docs_link path="architecture/authority/roles-and-capabilities.md">
            Roles, capabilities and role bindings
          </.docs_link>
        </:subtitle>
        <:actions>
          <.button variant="primary" id="new-binding" patch={~p"/bindings?new"}>
            Bind a role
          </.button>
        </:actions>
      </.header>

      <.header :if={@binding?}>
        Bind a role
        <:subtitle>
          To a person or an agent, where you manage bindings.
          <.link id="back-to-bindings" patch={~p"/bindings"} class="underline">
            Back to the bindings
          </.link>
        </:subtitle>
      </.header>

      <.form
        :if={@binding?}
        for={@bind_form}
        id="bind-form"
        phx-change="draft"
        phx-submit="bind"
        class="space-y-2"
      >
        <.input
          field={@bind_form[:principal_id]}
          type="select"
          label="Principal"
          options={@principal_options}
          prompt="Choose a person or an agent"
          required
        />
        <.picker
          id="role"
          name="binding[role_key]"
          label="Role"
          placeholder="Choose a role"
          value={@role && @role.key}
          options={role_options(@role_groups)}
        />
        <%= case @role && @role.scopes do %>
          <% nil -> %>
            <.input
              name="binding[scope]"
              id="binding_scope"
              type="select"
              label="Where"
              options={[]}
              prompt="Choose a role first"
              value=""
              disabled
            />
          <% [{label, encoded}] -> %>
            <div class="fieldset mb-2">
              <span class="label mb-1">Where</span>
              <p id="binding_scope_only" class="text-sm text-fg">{label}</p>
              <input type="hidden" id="binding_scope_value" name="binding[scope]" value={encoded} />
            </div>
          <% scopes -> %>
            <.input
              field={@bind_form[:scope]}
              type="select"
              label="Where"
              options={scopes}
              prompt="Choose where it holds"
              required
            />
        <% end %>
        <.button variant="primary" id="bind-button" phx-disable-with="Binding...">Bind</.button>
      </.form>

      <.table :if={not @binding?} id="bindings" rows={@streams.bindings}>
        <:col :let={{_id, listed}} label="Principal">{listed.principal}</:col>
        <:col :let={{_id, listed}} label="Role"><.binding_role listed={listed} /></:col>
        <:col :let={{_id, listed}} label="Scope"><.binding_scope binding={listed.binding} /></:col>
        <:action :let={{_id, listed}}>
          <.link
            id={"unbind-#{listed.binding.id}"}
            phx-click="unbind"
            phx-value-id={listed.binding.id}
            data-confirm={"Remove #{listed.binding.role} from #{listed.principal}?"}
          >
            Unbind
          </.link>
        </:action>
        <:empty>No role is bound within your scope yet.</:empty>
      </.table>

      <div class="space-y-3">
        <.disclosure
          :if={@application_roles != []}
          id="application-roles"
          title="What the application roles grant"
        >
          <section :for={{where, roles} <- @application_roles} class="mb-5 last:mb-0 text-[13px]">
            <h3 class="eh-eyebrow">{where}</h3>
            <div class="mt-2 space-y-3">
              <.role :for={role <- roles} role={role} />
            </div>
          </section>
        </.disclosure>

        <.disclosure id="platform-roles" title="What the platform roles grant">
          <dl class="space-y-4 text-[13px]">
            <div :for={{role, capabilities} <- @platform_roles} data-role={role}>
              <dt class="font-mono text-[12.5px] font-medium text-fg">{role}</dt>
              <dd class={[
                "mt-1.5 ml-0.5 grid grid-cols-[auto_minmax(0,1fr)] items-baseline gap-x-4 gap-y-1.5",
                "border-l border-line-soft pl-3"
              ]}>
                <%= for capability <- capabilities do %>
                  <span class="font-mono text-[12px] text-fg" data-capability={capability.name}>
                    {capability.name}
                  </span>
                  <span class="text-fg-secondary">{capability.description}</span>
                <% end %>
              </dd>
            </div>
          </dl>
        </.disclosure>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:principal_options, [])
     |> assign(:platform_roles, platform_roles())
     |> assign(:binding?, false)}
  end

  # `?new` opens the form in place of the list. The list is read whenever it is shown: what was
  # streamed to it while the form stood in its place is gone. The form is offered afresh each
  # time it opens.
  @impl true
  def handle_params(params, _uri, socket) do
    binding? = Map.has_key?(params, "new")
    title = if binding?, do: "Bind a role", else: "Role bindings"

    socket =
      socket
      |> assign(binding?: binding?, page_title: title)
      |> assign(:bind_form, to_form(%{}, as: :binding))
      |> assign(:role, nil)

    if binding? do
      scope = socket.assigns.current_scope

      {:noreply,
       socket |> assign(:principal_options, RoleBindings.principal_options(scope)) |> offer()}
    else
      {:noreply, load(socket)}
    end
  end

  # What the binder may bind, and where: read again with the bindings, since binding or unbinding
  # changes what the binder holds.
  defp offer(socket) do
    scope = socket.assigns.current_scope
    scope_options = RoleBindings.scope_options(scope)
    application_roles = application_roles(scope_options)

    socket
    |> assign(:scopes, Map.new(scope_options, fn {_label, s} -> {encode(s), s} end))
    |> assign(
      :role_groups,
      role_groups(scope, scope_options, socket.assigns.platform_roles, application_roles)
    )
    |> assign(
      :application_roles,
      Enum.map(application_roles, fn {label, _scope, roles} -> {label, roles} end)
    )
    |> reoffer_role()
  end

  # The role chosen, as it is offered now: one the binder may no longer bind is chosen no more, so
  # "Where" never lists the scopes of a role the picker no longer shows.
  defp reoffer_role(%{assigns: %{role: %{key: key}}} = socket),
    do: assign(socket, :role, offered_role(socket, key))

  defp reoffer_role(socket), do: socket

  # EhosWeb.Authorize has let only someone who manages bindings somewhere this far.
  defp load(socket) do
    case RoleBindings.list_bindings(socket.assigns.current_scope) do
      {:ok, listed} ->
        socket
        |> offer()
        |> stream(:bindings, listed, reset: true, dom_id: &"bindings-#{&1.binding.id}")

      # The binder removed their own last binding that manages bindings: the page is no longer theirs.
      {:error, :forbidden} ->
        push_navigate(socket, to: ~p"/")
    end
  end

  @impl true
  # What is entered so far is kept, so choosing a role does not reset the principal; and the role
  # comes back with it when a form is recovered after a reconnect. The picker sends its choice as
  # `binding[role_key]` with the form's change (D-86): where it can be bound follows from it.
  def handle_event("draft", params, socket) do
    binding = if is_map(params), do: params["binding"]
    draft = strings(binding, ["principal_id", "scope", "role_key"])
    role = offered_role(socket, draft["role_key"])

    {:noreply,
     socket
     |> assign(:bind_form, to_form(Map.delete(draft, "role_key"), as: :binding))
     |> assign(:role, role)}
  end

  def handle_event("bind", params, socket) do
    # Only strings reach the decision and the form: a crafted event can send anything.
    binding = if is_map(params), do: params["binding"]
    params = strings(binding, ["principal_id", "role_key", "scope"])
    %{"principal_id" => principal_id, "role_key" => key, "scope" => encoded} = params
    # The role offered under the key the picker sent; a key the page did not offer, as a crafted
    # event sends, goes to the decision as a role's name, to be refused and recorded there.
    role =
      case offered_role(socket, key) do
        %{name: name} -> name
        # Without the suffix that tells two descriptions of one role apart, so the decision is
        # about the role, and its refusal says why.
        nil -> key |> String.trim() |> String.replace(~r/~\d+\z/, "")
      end

    # A scope the binder does not manage is refused as not offered; whether the role holds there,
    # `RoleBindings.bind/4` decides.
    binding_scope = Map.get(socket.assigns.scopes, encoded, :not_offered)

    if role == "" do
      # Nothing was asked for: no decision to record.
      {:noreply, put_flash(socket, :error, "Choose a role.")}
    else
      bind(socket, params, principal_id, role, binding_scope)
    end
  end

  # An event can carry anything, or nothing, for the id: `unbind/2` refuses it as not found.
  def handle_event("unbind", params, socket) do
    id = if is_map(params) and is_binary(params["id"]), do: params["id"], else: ""

    case RoleBindings.unbind(socket.assigns.current_scope, id) do
      {:ok, binding} ->
        {:noreply,
         socket
         |> put_flash(:info, "Removed #{binding.role}.")
         # Reloaded, not only removed: an agent of the same person may now be beyond its owner.
         |> load()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  defp bind(socket, params, principal_id, role, binding_scope) do
    case RoleBindings.bind(socket.assigns.current_scope, principal_id, role, binding_scope) do
      {:ok, binding} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "Bound #{role}." <> pending_note(socket.assigns.current_scope, binding)
         )
         |> push_patch(to: ~p"/bindings")}

      {:error, reason} ->
        {:noreply,
         socket
         |> put_flash(:error, refusal(reason, role))
         |> assign(:bind_form, to_form(params, as: :binding))}
    end
  end

  defp encode(:platform), do: "platform"
  defp encode({:application, application_id}), do: "application:#{application_id}"

  defp encode({:application, application_id, environment_id}),
    do: "application:#{application_id}:#{environment_id}"

  # The roles the binder may bind somewhere, each with where (#295): a platform role wherever the
  # binder manages bindings and holds everything it grants (one only at the whole platform there
  # alone), and each application's roles in the environments where the version in force has them.
  # A role described differently in two environments, by two versions, is a row for each. A role
  # with nowhere to bind it is not offered.
  defp role_groups(scope, scope_options, platform_roles, application_roles) do
    within_binder = RoleBindings.within_binder(scope && scope.person)
    production = production_ids()

    platform =
      for {name, capabilities} <- platform_roles,
          scopes = platform_scopes(within_binder, name, scope_options, production),
          scopes != [] do
        %{
          key: name,
          name: name,
          title: name,
          subtitle: Enum.map_join(capabilities, "; ", & &1.description),
          scopes: scopes
        }
      end

    applications =
      for {label, scope, roles} <- application_roles, role <- roles do
        {role, {label, encode(scope)}}
      end
      |> Enum.group_by(fn {role, _where} -> role end, fn {_role, where} -> where end)
      |> Enum.group_by(fn {role, _wheres} -> role.name end)
      |> Enum.flat_map(fn {_name, versions} -> rows(versions) end)
      |> Enum.sort_by(&{&1.name, &1.key})
      |> Enum.group_by(&RoleBindings.namespace(&1.name))
      |> Enum.sort()

    Enum.reject([{"Platform", platform} | applications], fn {_group, roles} -> roles == [] end)
  end

  # One row for a role as every environment describes it; one per description when they differ,
  # each saying where.
  defp rows([{role, wheres}]), do: [row(role, wheres, role.name, nil)]

  defp rows(versions) do
    versions
    |> Enum.with_index(1)
    |> Enum.map(fn {{role, wheres}, n} ->
      row(role, wheres, "#{role.name}~#{n}", Enum.map_join(wheres, ", ", &elem(&1, 0)))
    end)
  end

  defp row(role, wheres, key, where) do
    grants = Enum.map_join(role.capabilities, ", ", & &1.label)

    %{
      key: key,
      name: role.name,
      title: if(where, do: "#{role.label} (#{where})", else: role.label),
      subtitle: "#{role.name} — #{grants}",
      scopes: wheres
    }
  end

  defp platform_scopes(within_binder, name, scope_options, production) do
    for {label, scope} <- scope_options,
        scope == :platform or not Authority.platform_only?(name),
        in_production?(scope, production) or not Authority.production_only?(name),
        within_binder.(name, scope),
        do: {label, encode(scope)}
  end

  # D-105: an environment where a role that approves only in production may be bound (#554).
  defp in_production?({:application, _application_id, environment_id}, production),
    do: MapSet.member?(production, environment_id)

  defp in_production?(_scope, _production), do: true

  defp production_ids do
    for %{type: :production, id: id} <- Environments.list_environments(),
        into: MapSet.new(),
        do: id
  end

  # The picker's options: each role offered, its title and what it grants, in its group.
  defp role_options(groups) do
    for {group, roles} <- groups do
      {group,
       for(role <- roles, do: %{value: role.key, title: role.title, subtitle: role.subtitle})}
    end
  end

  defp offered_role(_socket, key) when key in [nil, ""], do: nil

  defp offered_role(socket, key) do
    Enum.find_value(socket.assigns.role_groups, fn {_group, roles} ->
      Enum.find(roles, &(&1.key == key))
    end)
  end

  # The roles in force wherever the binder may bind one, with what each grants (#177), with the
  # scope each is in force at.
  defp application_roles(scope_options) do
    in_force =
      Applications.described_roles_in_force(
        for {_label, {:application, application_id, environment_id}} <- scope_options,
            do: {application_id, environment_id}
      )

    for {label, {:application, application_id, environment_id} = scope} <- scope_options,
        roles = Map.get(in_force, {application_id, environment_id}, []),
        roles != [],
        do: {label, scope, roles}
  end

  defp platform_roles do
    catalogue = Map.new(Authority.catalogue(), &{&1.name, &1})

    for {role, capabilities} <- Enum.sort(Authority.roles()),
        do: {role, Enum.map(capabilities, &Map.fetch!(catalogue, &1))}
  end

  @doc """
  The sentence for a refused binding or unbinding of `role` (nil when unbinding): the page's, and
  EHOS's API's for the same reason (`docs/refusals.md`).
  """
  @spec refusal(atom(), String.t() | nil) :: String.t()
  def refusal(:forbidden, _role),
    do: "That needs ehos.role_binding.manage over a scope that contains it."

  def refusal(:escalation, role),
    do: "You do not hold, in that scope, every capability #{role} grants."

  def refusal(:beyond_owner, role),
    do: "#{role} would give the agent more than its owner holds there."

  def refusal(:unknown_principal, _role), do: "Choose a person or an agent."
  def refusal(:unknown_scope, _role), do: "That application or environment no longer exists."

  def refusal(:not_its_environment, _role),
    do:
      "That is an ephemeral environment of another application, which holds nothing of this one."

  def refusal(:unknown_role, role),
    do:
      "#{role} is not a role. A platform role is ehos.NAME; an application's is APPLICATION.NAME."

  def refusal(:platform_only, role),
    do: "#{role} holds only at the whole platform: bind it there."

  def refusal(:production_only, role),
    do:
      "#{role} approves only in production: bind it at the application, in one of its " <>
        "production environments, or at the whole platform."

  def refusal(:needs_environment, role),
    do: "#{role} is an application's role: bind it in one of the application's environments."

  def refusal(:wrong_application, role),
    do: "#{role} belongs to another application than the one chosen."

  def refusal(:not_in_force, role),
    do: "#{role} is not a role of the version in force there."

  def refusal(:already_bound, role), do: "#{role} is bound there already."
  def refusal(:not_found, _role), do: "That binding no longer exists."

  def refusal(:last_administrator, _role),
    do:
      "That is the last administrator of the platform. Make someone else ehos.administrator first."

  defp strings(params, keys) when is_map(params),
    do: Map.new(keys, &{&1, if(is_binary(params[&1]), do: params[&1], else: "")})

  defp strings(_params, keys), do: Map.new(keys, &{&1, ""})

  # D-47: binding someone who has not joined ends the sign-in links they hold. Said, from what the
  # binding did, only to a binder who can invite them again.
  defp pending_note(_scope, %{sign_in_links_ended: 0}), do: ""

  defp pending_note(scope, _binding) do
    cond do
      not Authority.allowed?(scope.person, "ehos.people.manage", :platform) ->
        ""

      Ehos.Mailer.enabled?() ->
        " Their earlier sign-in link no longer works: they can ask for a new one."

      true ->
        " Their earlier sign-in link no longer works: invite them again for a new one."
    end
  end
end

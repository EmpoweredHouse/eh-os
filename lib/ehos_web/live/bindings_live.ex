defmodule EhosWeb.BindingsLive do
  @moduledoc """
  Lists, makes and removes role bindings, by principal, for whoever holds
  `ehos.role_binding.manage` somewhere: at
  `/bindings` each person or agent who holds a role inside the scopes the viewer manages, with how
  many and where; at `/bindings/:principal` one principal's bindings, by scope, each unbound there
  (D-31). Binding is at `?new` on either, in the list's place: where first, then any of the roles
  that can be bound there, each its own binding.

  A platform role is bound only by someone who holds every capability it grants in that scope; an
  application role only in one environment, as the version in force there declares it (D-32); an
  agent never beyond its owner. `Ehos.RoleBindings` decides each role, and the page says
  why it refused.

  The page of a person also shows a people manager the GitHub accounts the person linked, as their
  name and sign-in does (D-222).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.role_binding.manage", scope: :anywhere

  import EhosWeb.BindingComponents
  import EhosWeb.CapabilityComponents
  import EhosWeb.GitHubAccountComponents, only: [person_github: 1, person_accounts: 2]

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.People
  alias Ehos.RoleBindings
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.Forms
  alias EhosWeb.ResourceComponents

  # Refusals about the request, not a role: the first one decides the rest, which are not asked.
  @not_by_role [:forbidden, :unknown_principal, :unknown_scope, :not_its_environment]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <%= if @principal do %>
        <.object_header title={@heading} path={principal_path(@principal, @people_reader?)}>
          <:actions>
            <.button
              :if={@people_manager? and @principal.kind == :person}
              id="person-sign-in"
              navigate={~p"/people?edit=#{@principal.id}"}
            >
              Name and sign-in
            </.button>
          </:actions>
        </.object_header>
        <p id="principal-name" class="-mt-3 text-sm text-fg-secondary">
          {kind_said(@principal.kind)}: {@principal.label}.{if not @principal.bindable?,
            do: " You cannot bind a role to them."}
        </p>

        <.table_card id="principal-scopes" title="Roles" count={length(@listed)}>
          <:description>
            The roles that they hold where you manage role bindings. Each row says who gave it,
            until when and why.
            <.docs_link path="architecture/authority/roles-and-capabilities.md">
              Roles, capabilities and role bindings
            </.docs_link>
          </:description>
          <:actions>
            <.button
              :if={@principal.bindable?}
              variant="primary"
              id="new-binding"
              patch={~p"/bindings/#{@principal.id}?new"}
            >
              Give a role
            </.button>
          </:actions>
          <:form :if={@binding?}>
            <.bind_roles
              bind_form={@bind_form}
              principal={@principal}
              principal_options={@principal_options}
              places={@places}
              roles_here={@roles_here}
              chosen={@chosen}
              production_place?={@production_place?}
              outside_environments={@outside_environments}
              back={@back}
            />
          </:form>
          <:empty>They hold no role in the places where you manage role bindings.</:empty>
          <.table id="principal-scopes-table" rows={@listed} row_id={&"bindings-#{&1.binding.id}"}>
            <:col :let={listed} label="Where">
              <span id={"bindings-#{listed.binding.id}-where"}>
                <.binding_scope binding={listed.binding} />
              </span>
            </:col>
            <:col :let={listed} label="Role">
              <.binding_role listed={listed} reason? extend?={@principal.bindable?} />
              <span
                :if={listed.covered_by}
                id={"bindings-#{listed.binding.id}-included"}
                class="block text-[12.5px] text-fg-tertiary"
              >
                Adds nothing: {listed.covered_by} includes this role. You can remove it.
              </span>
            </:col>
            <:col :let={listed} label="">
              <span class="flex items-center justify-end gap-4">
                <.link
                  :if={@principal.bindable? and RoleBindings.ends(listed.binding) != :never}
                  id={"extend-#{listed.binding.id}"}
                  patch={extend_path(@principal, listed.binding)}
                  class="text-sm underline"
                >
                  Extend role binding
                </.link>
                <.link
                  id={"unbind-#{listed.binding.id}"}
                  phx-click="unbind"
                  phx-value-id={listed.binding.id}
                  data-confirm={unbind_confirmation(listed)}
                  class="text-sm underline"
                >
                  Remove role binding
                </.link>
              </span>
            </:col>
          </.table>
        </.table_card>

        <%!-- D-222: the accounts a person linked, for a people manager, as on their name and
             sign-in. --%>
        <.person_github :if={@github_accounts} accounts={@github_accounts} />
      <% else %>
        <.object_header title="Role bindings" />

        <.table_card
          id="principals"
          title="Role bindings"
          count={@count}
          search="search"
          query={@query}
        >
          <:description>
            A role binding gives a role to a person or an agent in one place: the whole platform, an
            application or an environment.
            <.docs_link path="architecture/authority/roles-and-capabilities.md">
              Roles, capabilities and role bindings
            </.docs_link>
          </:description>
          <:actions>
            <.button variant="primary" id="new-binding" patch={~p"/bindings?new"}>
              Give a role
            </.button>
          </:actions>
          <:notice>
            <p id="principals-notice" class="text-sm text-fg-secondary">
              The role decides what they can do there. If you remove the role binding, they lose
              what the role grants there.
            </p>
          </:notice>
          <:form :if={@binding?}>
            <.bind_roles
              bind_form={@bind_form}
              principal_options={@principal_options}
              places={@places}
              roles_here={@roles_here}
              chosen={@chosen}
              production_place?={@production_place?}
              outside_environments={@outside_environments}
              back={@back}
            />
          </:form>
          <:empty>
            <%= if @query == "" do %>
              No role bindings in the places where you manage them. Select Give a role to add one.
            <% else %>
              No person or agent has a name that holds "{@query}".
            <% end %>
          </:empty>
          <.table
            id="principals-table"
            rows={@streams.principals}
            row_link={fn {_id, held} -> {:patch, ~p"/bindings/#{held.id}"} end}
            row_label={fn {_id, held} -> held.label end}
          >
            <:col :let={{_id, held}} label="Principal">
              <span class="text-fg">{held.label}</span>
            </:col>
            <:col :let={{_id, held}} label="Kind">{held.kind}</:col>
            <:col :let={{_id, held}} label="Roles">{held.count}</:col>
            <:col :let={{_id, held}} label="Where">{held.where}</:col>
          </.table>
        </.table_card>
      <% end %>

      <div :if={is_nil(@principal) or @binding?} class="space-y-3">
        <.disclosure
          :if={@application_roles != []}
          id="application-roles"
          title="What each application role grants"
        >
          <section :for={{where, roles} <- @application_roles} class="mb-5 last:mb-0 text-[13px]">
            <h3 class="eh-eyebrow">{where}</h3>
            <div class="mt-2 space-y-3">
              <.role :for={role <- roles} role={role} />
            </div>
          </section>
        </.disclosure>

        <.disclosure id="platform-roles" title="What each platform role grants">
          <p class="mb-4 text-[13px] text-fg-secondary">
            Each platform role also opens the console and the API of EHOS.
          </p>
          <dl class="space-y-4 text-[13px]">
            <div :for={{role, capabilities} <- @platform_roles} data-role={role}>
              <dt class="font-mono text-[12.5px] font-medium text-fg">{role}</dt>
              <dd class="mt-1 ml-0.5 text-fg-secondary">{Authority.role_description(role)}</dd>
              <dd
                :if={included(role) != []}
                class="mt-1 ml-0.5 text-fg-secondary"
                data-includes={role}
              >
                Includes {Enum.join(included(role), ", ")}. If a person holds {role}, these roles add
                nothing in the same place or in a place inside it.
              </dd>
              <%!-- On a narrow screen each description goes under its capability: beside a long name
                   it had a column of one word a line. --%>
              <dd class={[
                "mt-1.5 ml-0.5 grid items-baseline gap-y-0.5 border-l border-line-soft pl-3",
                "sm:grid-cols-[auto_minmax(0,1fr)] sm:gap-x-4 sm:gap-y-1.5"
              ]}>
                <%= for capability <- shown(capabilities) do %>
                  <span
                    class="font-mono text-[12px] text-fg max-sm:mt-2 max-sm:first:mt-0"
                    data-capability={capability.name}
                  >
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

  attr :bind_form, Phoenix.HTML.Form, required: true
  attr :principal, :any, default: nil, doc: "the principal the page shows, or nil on the list"
  attr :principal_options, :list, required: true
  attr :places, :list, required: true
  attr :roles_here, :list, required: true
  attr :chosen, :list, required: true
  attr :production_place?, :boolean, required: true
  attr :outside_environments, :list, required: true
  attr :back, :string, required: true

  # "Give a role", under the head of the card: where first, then the roles bound there (#703).
  defp bind_roles(assigns) do
    ~H"""
    <.form
      for={@bind_form}
      id="bind-form"
      phx-change="draft"
      phx-submit="bind"
      class="max-w-2xl space-y-2"
    >
      <%= if @principal do %>
        <input type="hidden" name="binding[principal_id]" value={@principal.id} />
      <% else %>
        <.input
          field={@bind_form[:principal_id]}
          type="select"
          label="Principal"
          options={@principal_options}
          prompt="Choose a person or an agent"
          required
        />
      <% end %>
      <.input
        field={@bind_form[:scope]}
        type="select"
        label="Where"
        options={@places}
        prompt="Choose a place"
        required
      />
      <fieldset :if={@roles_here != []} id="binding-roles" class="space-y-3 pt-1">
        <legend class="label mb-1">Roles</legend>
        <section :for={{group, roles} <- @roles_here} class="space-y-1.5">
          <h3 class="eh-eyebrow">{group}</h3>
          <label
            :for={role <- roles}
            id={"binding-role-#{role.key}"}
            class={[
              "flex items-start gap-2.5 text-[13.5px]",
              if(role.held? or role.covered_by, do: "opacity-60"),
              if(not role.held?, do: "cursor-pointer")
            ]}
          >
            <input
              type="checkbox"
              name="binding[roles][]"
              value={role.key}
              checked={role.key in @chosen or role.held?}
              disabled={role.held?}
              class="checkbox checkbox-sm mt-0.5"
            />
            <span>
              <span class="text-fg">{role.title}</span>
              <span :if={role.held?} class="ml-1.5 text-xs text-fg-tertiary">bound already</span>
              <span
                :if={role.extends?}
                id={"binding-role-#{role.key}-extends"}
                class="block text-xs text-fg-secondary"
              >
                Bound already. Choose it to give the role binding a new end and reason.
              </span>
              <span
                :if={not role.held? and role.covered_by}
                id={"binding-role-#{role.key}-included"}
                class="block text-xs text-fg-secondary"
              >
                Included already: they hold {role.covered_by}. You do not need to bind it.
              </span>
              <span class="block text-xs text-fg-tertiary">{role.subtitle}</span>
            </span>
          </label>
        </section>
      </fieldset>
      <p
        :if={@bind_form[:scope].value in [nil, ""]}
        id="binding-roles-later"
        class="text-sm text-fg-tertiary"
      >
        Choose a place. The roles that you can bind there show here.
      </p>
      <div
        :if={@production_place? and Enum.any?(@chosen, &RoleBindings.expiring_role?/1)}
        id="binding-ends"
        class="space-y-2 pt-1"
      >
        <p class="text-sm text-fg-secondary">
          In a production environment, a role binding of ehos.data_reader or ehos.data_writer
          ends after the duration that you choose, and needs a reason.
        </p>
        <.input
          field={@bind_form[:duration]}
          type="select"
          label="Duration"
          options={duration_options()}
        />
        <.input
          field={@bind_form[:reason]}
          type="text"
          label="Reason"
          placeholder="Check the invoices of support ticket 4711"
          maxlength="500"
          phx-debounce="300"
        />
      </div>
      <ResourceComponents.outside_notice
        :if={@outside_environments != [] and Enum.any?(@chosen, &(&1 in data_roles()))}
        id="binding-outside-notice"
        environments={@outside_environments}
      />
      <.field_errors id="binding_roles-errors" errors={Forms.errors(@bind_form, :roles)} />
      <div class="flex flex-wrap gap-2 pt-2">
        <.button variant="primary" id="bind-button" phx-disable-with="Binding...">
          {bind_label(@chosen)}
        </.button>
        <.button id="back-to-bindings" patch={@back}>Cancel</.button>
      </div>
    </.form>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:principal_options, [])
     |> assign(:platform_roles, platform_roles())
     |> assign(:application_roles, [])
     |> assign(:principal, nil)
     |> assign(held: MapSet.new(), held_for: nil)
     |> assign(scopes: %{}, role_groups: [], places: [], roles_here: [], chosen: [])
     |> assign(:production_scopes, MapSet.new())
     |> assign(:binding?, false)
     # D-170: where a data role opens nothing in the place chosen, said when one is chosen.
     |> assign(:outside_environments, [])
     # D-203: whether the place chosen is a production environment, where a data role ends.
     |> assign(:production_place?, false)
     |> assign(listed: [], query: "", count: 0)
     |> stream_configure(:principals, dom_id: &"principals-#{&1.id}")
     |> stream(:principals, [])}
  end

  # `?new` opens the form under the head of the card, above the list or the principal's role
  # bindings, which stay (D-223). What is listed is read again whenever the address changes. The
  # form is offered afresh each time it opens.
  @impl true
  def handle_params(params, _uri, socket) do
    case principal(socket.assigns.current_scope, params) do
      :unknown ->
        {:noreply,
         socket
         |> put_flash(:error, "There is no such person or agent to bind.")
         |> push_navigate(to: ~p"/bindings")}

      principal ->
        binding? = Map.has_key?(params, "new")
        people_reader? = people_reader?(socket)
        heading = heading(socket, principal, people_reader?)

        socket =
          socket
          |> assign(principal: principal, binding?: binding?)
          |> assign(:people_manager?, people_manager?(socket))
          |> assign(:people_reader?, people_reader?)
          |> assign(:heading, heading)
          |> assign(:github_accounts, github_accounts(socket, principal))
          |> assign(:page_title, title(binding?, principal, heading))
          |> assign(:back, back(principal))
          |> assign(:bind_form, bind_form(%{}))
          |> assign(:chosen, [])

        cond do
          # #703: someone who can be bound no role, shown for the roles they hold, has no form.
          (binding? and principal) && not principal.bindable? ->
            {:noreply, push_patch(socket, to: socket.assigns.back)}

          binding? ->
            {:noreply,
             socket |> load() |> offer_form(principal) |> chosen_in(params) |> roles_here()}

          true ->
            {:noreply, load(socket)}
        end
    end
  end

  # The principal the address names: one the form offers, a person not disabled or their agent; or
  # anyone else who holds a role where the viewer manages bindings, a disabled person or their
  # agent, an application's workload or a deployment from CI, shown for what they hold and bound
  # nothing.
  # Anyone else is no one to the viewer. Nil at the list's.
  defp principal(scope, %{"principal" => id}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> bindable(scope, id) || holding(scope, id)
      :error -> :unknown
    end
  end

  defp principal(_scope, _params), do: nil

  defp bindable(scope, id) do
    case RoleBindings.principal_option(scope, id) do
      %{} = principal -> Map.put(principal, :bindable?, true)
      nil -> nil
    end
  end

  defp holding(scope, id) do
    case RoleBindings.list_bindings(scope, id) do
      # What they hold is listed by load/1 from here, not read again (#715).
      {:ok, [held | _] = listed} ->
        %{id: id, kind: held.kind, label: held.principal, bindable?: false, listed: listed}

      _none ->
        :unknown
    end
  end

  defp kind_said(:agent), do: "An agent"
  defp kind_said(:workload), do: "An application's workload"
  defp kind_said(:deployment_identity), do: "A deployment from CI"
  defp kind_said(_person), do: "A person"

  # The form: whom it may name, unless it names one already, what the binder may bind and where,
  # and what the one it names holds already, which it shows as bound.
  defp offer_form(socket, nil) do
    socket
    |> assign(:principal_options, RoleBindings.principal_options(socket.assigns.current_scope))
    |> assign(held: MapSet.new(), held_for: nil)
    |> offer()
  end

  defp offer_form(socket, principal),
    do: socket |> assign(held: held(socket, principal.id), held_for: principal.id) |> offer()

  # D-203: "Extend role binding" opens the form at the role binding's place with its role chosen.
  # The address can name anything: a place the binder does not manage, or a role it does not offer,
  # is left out, as roles_here/1 leaves out a role the place does not offer.
  defp chosen_in(socket, %{"scope" => encoded, "role" => role})
       when is_binary(encoded) and is_binary(role) do
    if Map.has_key?(socket.assigns.scopes, encoded) do
      socket
      |> assign(:bind_form, bind_form(%{"scope" => encoded}))
      |> assign(:production_place?, encoded in socket.assigns.production_scopes)
      |> assign(:outside_environments, outside_in(socket.assigns.scopes, encoded))
      |> assign(:chosen, [role])
    else
      socket
    end
  end

  defp chosen_in(socket, _params), do: socket

  defp extend_path(principal, binding) do
    place = encode({:application, binding.application_id, binding.environment_id})
    ~p"/bindings/#{principal.id}?#{[new: "", scope: place, role: binding.role]}"
  end

  # What the principal holds where the viewer manages bindings, by place and role.
  defp held(socket, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        socket.assigns.current_scope
        |> RoleBindings.held_roles(id)
        |> MapSet.new()

      :error ->
        MapSet.new()
    end
  end

  defp title(true, _principal, _heading), do: "Bind roles"
  defp title(false, nil, _heading), do: "Role bindings"
  defp title(false, _principal, heading), do: heading

  # A person's page is titled as People titles it, `name || email`, for a reader of People, from
  # the read of one person the API makes; anyone else, as an application administrator who binds
  # roles, is not shown the name and is not asked, so their visit records no refused read (#2374).
  # The principal's label, an email or an agent's name, titles every other page.
  defp heading(socket, %{kind: :person} = principal, true = _people_reader?) do
    case People.read_person(socket.assigns.current_scope, principal.id) do
      {:ok, person, _list} -> person.name || person.email
      {:error, _forbidden_or_not_found} -> principal.label
    end
  end

  defp heading(_socket, nil, _people_reader?), do: nil
  defp heading(_socket, principal, _people_reader?), do: principal.label

  defp back(nil), do: ~p"/bindings"
  defp back(principal), do: ~p"/bindings/#{principal.id}"

  # What the binder may bind, and where: read again with the bindings, since binding or unbinding
  # changes what the binder holds.
  defp offer(socket) do
    scope = socket.assigns.current_scope
    scope_options = RoleBindings.scope_options(scope)
    application_roles = application_roles(scope_options)

    production = production_ids()

    role_groups =
      role_groups(
        scope,
        {scope_options, production},
        socket.assigns.platform_roles,
        application_roles
      )

    # The places where some role can be bound, in the order the binder's scopes come.
    places =
      for {label, binding_scope} <- scope_options,
          encoded = encode(binding_scope),
          Enum.any?(role_groups, fn {_group, roles} -> Enum.any?(roles, &here?(&1, encoded)) end),
          do: {label, encoded}

    socket
    |> assign(:scopes, Map.new(scope_options, fn {_label, s} -> {encode(s), s} end))
    # D-203: the production environments among them, read once with the places, not per event.
    |> assign(
      :production_scopes,
      for(
        {_label, {:application, _app, environment_id} = s} <- scope_options,
        MapSet.member?(production, environment_id),
        into: MapSet.new(),
        do: encode(s)
      )
    )
    |> assign(:role_groups, role_groups)
    |> assign(:places, places)
    |> assign(
      :application_roles,
      Enum.map(application_roles, fn {label, _scope, roles} -> {label, roles} end)
    )
  end

  defp here?(role, encoded), do: Enum.any?(role.scopes, fn {_label, e} -> e == encoded end)

  # The roles that can be bound where the form says, grouped as they are offered; the roles chosen
  # are kept only as far as they are among them.
  defp roles_here(socket) do
    encoded = socket.assigns.bind_form[:scope].value

    groups = offered_at(socket, encoded)
    keys = for {_group, roles} <- groups, role <- roles, not role.held?, do: role.key

    socket
    |> assign(:roles_here, groups)
    |> assign(:chosen, Enum.filter(socket.assigns.chosen, &(&1 in keys)))
  end

  # The roles offered at a place, grouped, each marked when the one the form names holds it there.
  defp offered_at(_socket, encoded) when encoded in [nil, ""], do: []

  defp offered_at(socket, encoded) do
    held = socket.assigns.held
    place = Map.get(socket.assigns.scopes, encoded)
    production = socket.assigns.production_scopes

    for {group, roles} <- socket.assigns.role_groups,
        roles =
          for(
            role <- roles,
            here?(role, encoded),
            do:
              role
              |> held_there(held, place, encoded in production)
              |> Map.put(:covered_by, covered_by(held, place, role.name))
          ),
        roles != [],
        do: {group, roles}
  end

  # D-203: a data role's role binding in a production environment is bound again to extend it, so
  # held there it stays a choice.
  defp held_there(role, held, place, production?) do
    held? = MapSet.member?(held, {place, role.name})
    extends? = held? and production? and RoleBindings.expiring_role?(role.name)
    Map.merge(role, %{held?: held? and not extends?, extends?: extends?})
  end

  # EhosWeb.Authorize has let only someone who manages bindings somewhere this far. The list reads
  # every binding in the viewer's scopes, and what roles grant beside it; a principal's page, only
  # theirs.
  defp load(socket) do
    scope = socket.assigns.current_scope

    case socket.assigns.principal do
      nil ->
        all_principals(socket, scope)

      # Read just now, to know whom the page shows (#715).
      %{listed: listed} = principal ->
        socket
        |> assign(:principal, Map.delete(principal, :listed))
        |> assign(:listed, binding_rows(listed))

      principal ->
        principal_groups(socket, scope, principal)
    end
  end

  defp all_principals(socket, scope), do: socket |> offer() |> list_principals(scope)

  # The principals alone, as a search reads them again, without the form's offer.
  defp list_principals(socket, scope) do
    case RoleBindings.list_bindings(scope) do
      {:ok, listed} ->
        shown = searched(principals(listed), socket.assigns.query)

        socket
        |> assign(:count, length(shown))
        |> stream(:principals, shown, reset: true)

      {:error, :forbidden} ->
        left(socket)
    end
  end

  # The principals whose name holds `query`, any case; all of them for an empty one.
  defp searched(principals, query) do
    needle = query |> String.trim() |> String.downcase()
    Enum.filter(principals, &String.contains?(String.downcase(&1.label), needle))
  end

  defp principal_groups(socket, scope, principal) do
    case RoleBindings.list_bindings(scope, principal.id) do
      {:ok, listed} -> assign(socket, :listed, binding_rows(listed))
      {:error, :forbidden} -> left(socket)
    end
  end

  # D-223: the path to a person's page is People's, for whoever may open People; an agent, whom
  # People does not list, and anyone else are reached from the list of role bindings.
  defp principal_path(%{kind: :person}, true = _people_reader?), do: [{"People", ~p"/people"}]
  defp principal_path(_principal, _people_reader?), do: [{"Role bindings", ~p"/bindings"}]

  # The page of a person links to their name and sign-in for whoever may open it (D-223).
  defp people_manager?(socket) do
    person = socket.assigns.current_scope.person
    Authority.allowed?(person, "ehos.people.manage", :platform)
  end

  # Asked on each patch, as `people_manager?/1` is: an application administrator binds roles but
  # does not read People.
  defp people_reader?(socket) do
    held = Authority.held(socket.assigns.current_scope.person)
    EhosWeb.Authorize.permits?(held, EhosWeb.PeopleLive.__authorize__())
  end

  # The accounts the API gives a people manager, of a person only; nil for anyone else.
  defp github_accounts(socket, %{kind: :person, id: id}),
    do: person_accounts(socket.assigns.current_scope, id)

  defp github_accounts(_socket, _principal), do: nil

  # The binder removed their own last binding that manages bindings: the page is no longer theirs.
  defp left(socket), do: push_navigate(socket, to: ~p"/")

  # Each principal holding a role here: how many, and where, in short.
  defp principals(listed) do
    listed
    |> Enum.group_by(& &1.binding.principal_id)
    |> Enum.map(fn {id, [first | _] = held} ->
      %{
        id: id,
        label: first.principal,
        kind: first.kind,
        count: length(held),
        where: where(Enum.map(held, & &1.binding))
      }
    end)
    |> Enum.sort_by(&String.downcase(&1.label))
  end

  # Where, in short, by the names of each binding's application and environment.
  defp where(bindings) do
    bindings
    |> Enum.map(&{&1.application && &1.application.name, &1.environment && &1.environment.name})
    |> places_said()
  end

  # A principal's role bindings, one row each, by where they hold: the whole platform, then each
  # application, at the application and then in each of its environments, and by role there. A
  # column "Where" takes the place of a group of rows for each place (D-223).
  defp binding_rows(listed) do
    listed
    |> Enum.map(fn one -> Map.put(one, :covered_by, including(one)) end)
    |> Enum.sort_by(&{order(&1.binding), &1.binding.role})
  end

  defp order(%{application: nil}), do: {0, "", 0, ""}
  defp order(%{application: application, environment: nil}), do: {1, application.name, 0, ""}

  defp order(%{application: application, environment: environment}),
    do: {1, application.name, 1, environment.name}

  defp bind_label([_one]), do: "Bind 1 role"
  defp bind_label([_ | _] = chosen), do: "Bind #{length(chosen)} roles"
  defp bind_label([]), do: "Bind roles"

  @impl true
  # D-39: only text narrows the list; anything else shows it whole.
  def handle_event("search", params, socket) do
    query = if is_map(params) and is_binary(params["query"]), do: params["query"], else: ""
    socket = assign(socket, :query, query)

    # A principal's page has no search: a search sent there, as only a crafted one is, reads nothing.
    {:noreply,
     if(socket.assigns.principal,
       do: socket,
       else: list_principals(socket, socket.assigns.current_scope)
     )}
  end

  # What is entered so far is kept, so choosing where does not reset the principal; and the roles
  # chosen come back with it when a form is recovered after a reconnect. The roles listed follow
  # from where.
  # A form's event where none is open, as only a crafted one is, changes nothing.
  def handle_event(form_event, _params, %{assigns: %{binding?: false}} = socket)
      when form_event in ["draft", "bind"],
      do: {:noreply, socket}

  def handle_event("draft", params, socket) do
    binding = if is_map(params), do: params["binding"]
    draft = strings(binding, ["principal_id", "scope", "duration", "reason"])

    {:noreply,
     socket
     |> assign(:bind_form, bind_form(draft))
     |> assign(:outside_environments, outside_in(socket.assigns.scopes, draft["scope"]))
     |> assign(:production_place?, draft["scope"] in socket.assigns.production_scopes)
     |> chosen_held(draft["principal_id"])
     |> assign(:chosen, keys(binding))
     |> roles_here()}
  end

  def handle_event("bind", params, socket) do
    # Only strings reach the decision and the form: a crafted event can send anything.
    binding = if is_map(params), do: params["binding"]
    params = strings(binding, ["principal_id", "scope", "duration", "reason"])
    %{"principal_id" => principal_id, "scope" => encoded} = params
    keys = keys(binding)

    # A scope the binder does not manage is refused as not offered; whether each role holds there,
    # `RoleBindings.bind/4` decides.
    binding_scope = Map.get(socket.assigns.scopes, encoded, :not_offered)

    # No more roles than the place offers, and one more, which a crafted event may name to have
    # it refused and recorded.
    offered = for {_group, roles} <- offered_at(socket, encoded), role <- roles, do: role.key

    cond do
      keys == [] ->
        # Nothing was asked for: no decision to record.
        {:noreply, kept(socket, params, [], roles: "Choose at least 1 role.")}

      length(keys) > length(offered) + 1 ->
        {:noreply,
         kept(socket, params, [],
           roles: "The form sent more roles than that place has. Choose the roles again."
         )}

      true ->
        terms =
          if encoded in socket.assigns.production_scopes, do: terms(params), else: %{}

        bound(socket, params, decide(socket, principal_id, binding_scope, keys, terms))
    end
  end

  # An event can carry anything, or nothing, for the id: `unbind/2` refuses it as not found.
  def handle_event("unbind", params, socket) do
    id = if is_map(params) and is_binary(params["id"]), do: params["id"], else: ""

    case RoleBindings.unbind(socket.assigns.current_scope, id) do
      {:ok, binding} ->
        {:noreply,
         socket
         |> put_flash(:info, "You removed the role binding #{binding.role}.")
         # Reloaded, not only removed: an agent of the same person may now be beyond its owner.
         |> load()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  # Each role decided on its own, in the order sent, until a refusal about the request rather than
  # a role, which the rest would get too: they are not asked, and stay chosen.
  defp decide(socket, principal_id, binding_scope, keys, terms) do
    Enum.reduce_while(keys, [], fn key, decided ->
      role = role_name(socket, key)
      terms = if RoleBindings.expiring_role?(role), do: terms, else: %{}

      result =
        RoleBindings.bind(socket.assigns.current_scope, principal_id, role, binding_scope, terms)

      decided = [{key, role, result} | decided]

      case result do
        {:error, reason} when reason in @not_by_role -> {:halt, decided}
        _bound_or_refused -> {:cont, decided}
      end
    end)
    |> Enum.reverse()
    |> then(fn decided ->
      decided ++ for key <- Enum.drop(keys, length(decided)), do: {key, nil, :not_asked}
    end)
  end

  # On the list's form, what the person or agent chosen holds, which shows as bound (#703).
  defp chosen_held(%{assigns: %{principal: nil, held_for: id}} = socket, id), do: socket

  defp chosen_held(%{assigns: %{principal: nil}} = socket, id),
    do: assign(socket, held: held(socket, id), held_for: id)

  defp chosen_held(socket, _id), do: socket

  defp bind_form(params, errors \\ []) do
    # D-203: the installation's default duration until the binder chooses another.
    params =
      Map.update(
        params,
        "duration",
        default_hours(),
        &if(&1 in [nil, ""], do: default_hours(), else: &1)
      )

    Forms.form(
      %{
        principal_id: :string,
        scope: :string,
        roles: :string,
        duration: :string,
        reason: :string
      },
      params,
      as: :binding,
      errors: errors
    )
  end

  # D-203: the duration and the reason a data role's role binding in a production environment is
  # given; on any other place the decision refuses them, so they are sent only for those roles and
  # only where the form showed them. A duration the page did not offer goes as it came, and the
  # decision refuses it.
  defp terms(%{"duration" => duration, "reason" => reason}),
    do: %{duration: seconds(duration), reason: reason}

  defp seconds(""), do: nil

  defp seconds(hours) do
    case Integer.parse(hours) do
      {hours, ""} -> hours * 3_600
      _other -> hours
    end
  end

  defp default_hours,
    do: Integer.to_string(div(RoleBindings.production_durations().default_duration, 3_600))

  # The durations offered, up to the installation's longest, with its default among them.
  defp duration_options do
    %{default_duration: default, max_duration: max} = RoleBindings.production_durations()

    ([1, 4, 8, 24, 72, 168, 720, 2_160] ++ [div(default, 3_600), div(max, 3_600)])
    |> Enum.filter(&(&1 * 3_600 <= max))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&{hours_label(&1), Integer.to_string(&1)})
  end

  defp hours_label(1), do: "1 hour"
  defp hours_label(24), do: "1 day"
  defp hours_label(hours) when rem(hours, 24) == 0, do: "#{div(hours, 24)} days"
  defp hours_label(hours), do: "#{hours} hours"

  defp kept(socket, params, chosen, errors) do
    socket
    |> assign(:bind_form, bind_form(params, errors))
    |> assign(:chosen, chosen)
    |> roles_here()
  end

  # The role offered under the key the form sent; a key the page did not offer, as a crafted event
  # sends, goes to the decision as a role's name, to be refused and recorded there, without the
  # suffix that tells two descriptions of one role apart, so its refusal says why.
  defp role_name(socket, key) do
    case offered_role(socket, key) do
      %{name: name} -> name
      nil -> key |> String.trim() |> String.replace(~r/~\d+\z/, "")
    end
  end

  # What was bound is said, and why the rest was refused, each sentence once; what was refused or
  # not asked stays chosen. Once nothing was, back to where the form was opened from.
  defp bound(socket, params, decided) do
    made = for {_key, role, {:ok, binding}} <- decided, do: {role, binding}
    refused = for {key, role, {:error, reason}} <- decided, do: {key, role, reason}
    not_asked = for {key, _role, :not_asked} <- decided, do: key
    scope = socket.assigns.current_scope

    # D-203: what the decision did, not what the form read before it.
    {extended, made} = Enum.split_with(made, fn {_role, binding} -> binding.extended end)

    socket = flash_bound(socket, scope, made, extended)

    case refused do
      [] ->
        {:noreply, push_patch(socket, to: socket.assigns.back)}

      # Each reason under the field it is about: the principal, the place, or the roles; one about
      # who may bind at all in the flash.
      refused ->
        {flashed, errors} =
          refused
          |> Enum.map(fn {_key, role, reason} ->
            {reason_field(socket, reason), refusal(reason, role)}
          end)
          |> Enum.uniq()
          |> Enum.split_with(fn {field, _said} -> field == :flash end)

        {:noreply,
         socket
         |> flash_refused(flashed)
         |> offer_form(socket.assigns.principal)
         |> chosen_held(params["principal_id"])
         |> kept(params, Enum.map(refused, &elem(&1, 0)) ++ not_asked, errors)}
    end
  end

  defp flash_bound(socket, _scope, [], []), do: socket

  defp flash_bound(socket, scope, made, extended),
    do:
      put_flash(
        socket,
        :info,
        String.trim_leading(bound_said(scope, made) <> extended_said(extended))
      )

  defp flash_refused(socket, []), do: socket

  defp flash_refused(socket, flashed),
    do: put_flash(socket, :error, Enum.map_join(flashed, " ", &elem(&1, 1)))

  # Where a refusal is said: a principal chosen in the form, the place, or the roles; anything
  # about who may bind at all, or about a principal the page names, in the flash.
  defp reason_field(%{assigns: %{principal: nil}}, :unknown_principal), do: :principal_id

  defp reason_field(_socket, reason) when reason in [:unknown_scope, :not_its_environment],
    do: :scope

  defp reason_field(_socket, reason) when reason in [:forbidden, :unknown_principal], do: :flash

  defp reason_field(_socket, reason) when reason in [:reason_required, :invalid_reason],
    do: :reason

  defp reason_field(_socket, :invalid_duration), do: :duration
  defp reason_field(_socket, _reason), do: :roles

  # D-203: a role binding bound again was extended; its new end is said.
  defp extended_said(extended) do
    Enum.map_join(extended, fn {role, binding} ->
      " You extended the role binding #{role}. It ends #{Format.at(binding.expires_at)}."
    end)
  end

  # What was bound, and once whether a sign-in link ended with it.
  defp bound_said(_scope, []), do: ""

  defp bound_said(scope, made) do
    note =
      Enum.find_value(made, "", fn {_role, binding} ->
        case pending_note(scope, binding) do
          "" -> nil
          note -> note
        end
      end)

    "You bound #{Enum.map_join(made, ", ", &elem(&1, 0))}." <> note
  end

  # The roles a form sent: text only, each once; past any place's count, as only a crafted event
  # sends, more than enough to be refused as too many.
  defp keys(%{"roles" => roles}) when is_list(roles) do
    roles |> Enum.take(1_000) |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()
  end

  defp keys(_binding), do: []

  # D-170: the roles that grant the data capabilities, which open nothing on a database outside.
  defp data_roles,
    do: for({role, capabilities} <- Authority.roles(), "ehos.data.read" in capabilities, do: role)

  # Only within the place the binder chose, which they manage: no other environment is named.
  defp outside_in(scopes, encoded) do
    case Map.fetch(scopes, encoded) do
      {:ok, place} -> Ehos.Resources.outside_environments(place)
      :error -> []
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
  defp role_groups(scope, {scope_options, production}, platform_roles, application_roles) do
    within_binder = RoleBindings.within_binder(scope && scope.person)

    platform =
      for {name, _capabilities} <- platform_roles,
          scopes = platform_scopes(within_binder, name, scope_options, production),
          scopes != [] do
        %{
          key: name,
          name: name,
          title: name,
          subtitle: Authority.role_description(name),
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
        match?({:application, _application, _environment}, scope) or
          not Authority.environment_only?(name),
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

  # What a platform role grants, without opening the console, which every one of them grants and
  # the page says once; kept for the role that grants nothing else.
  defp shown([_only] = capabilities), do: capabilities
  defp shown(capabilities), do: Enum.reject(capabilities, &(&1.name == "ehos.console.use"))

  defp included(role), do: Authority.included_roles(role)

  # A covered role binding takes nothing away while the one that covers it stays.
  defp unbind_confirmation(%{covered_by: nil} = listed) do
    "Remove the role binding #{listed.binding.role} for #{listed.principal}? " <>
      "They lose what this role grants here. You can bind it again later."
  end

  defp unbind_confirmation(listed) do
    "Remove the role binding #{listed.binding.role} for #{listed.principal}? " <>
      "#{listed.covered_by} still grants what this role grants here. You can bind it again later."
  end

  # The other platform role, with where it holds, that already grants all that `role` grants at
  # `place` (`Ehos.RoleBindings.included_by/3`). Nil when none does, as for every role of an
  # application.
  defp covered_by(held, place, role) do
    case RoleBindings.included_by(held, place, role) do
      nil -> nil
      found -> including_label(found, place)
    end
  end

  defp including(%{included_by: nil}), do: nil

  defp including(%{included_by: including, binding: binding}),
    do:
      including_label(
        {RoleBindings.scope_of(including), including.role},
        RoleBindings.scope_of(binding)
      )

  defp including_label({place, other}, place), do: other
  defp including_label({:platform, other}, _place), do: "#{other} at the whole platform"
  defp including_label({_application, other}, _place), do: "#{other} at the application"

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
    do:
      "You cannot manage role bindings there. " <>
        "None of your roles grants ehos.role_binding.manage at that place."

  def refusal(:escalation, role),
    do: "You cannot bind #{role} there. It grants capabilities that you do not hold there."

  def refusal(:beyond_owner, role),
    do:
      "You cannot bind #{role} to this agent there. " <>
        "It grants more than the owner of the agent holds there."

  def refusal(:unknown_principal, _role), do: "Choose a person or an agent."
  def refusal(:unknown_scope, _role), do: "That application or environment no longer exists."

  def refusal(:not_its_environment, _role),
    do:
      "That is an ephemeral environment of another application. " <>
        "Choose an environment of this application."

  def refusal(:unknown_role, role),
    do:
      "#{role} is not a role. A platform role is ehos.NAME. " <>
        "A role of an application is APPLICATION.NAME."

  def refusal(:platform_only, role),
    do: "#{role} applies only at the whole platform. Bind it there."

  def refusal(:production_only, role),
    do:
      "#{role} approves only in production. Bind it at the whole platform, at the " <>
        "application or in a production environment."

  def refusal(:environment_only, role),
    do: "#{role} applies only in one environment of one application. Bind it there."

  def refusal(:needs_environment, role),
    do: "#{role} is a role of an application. Bind it in one environment of the application."

  def refusal(:wrong_application, role),
    do: "#{role} is a role of another application than the one that you chose."

  def refusal(:not_in_force, role),
    do: "#{role} is not a role of the current version there."

  def refusal(:already_bound, role), do: "They hold #{role} there already."

  def refusal(:reason_required, role),
    do: "Give a reason. A role binding of #{role} in a production environment needs one."

  def refusal(:invalid_reason, _role),
    do:
      "The reason is not valid. Write it on one line, from 10 to 500 characters, with no " <>
        "control or invisible characters."

  def refusal(:invalid_duration, _role),
    do:
      "The duration is not valid. Choose a duration from 1 hour to " <>
        "#{div(RoleBindings.production_durations().max_duration, 3_600)} hours, the longest " <>
        "time the installation allows."

  def refusal(:not_expiring, role),
    do:
      "A role binding of #{role} there has no end and no reason. Bind it without a duration " <>
        "and without a reason."

  def refusal(:not_found, _role), do: "That role binding no longer exists."

  def refusal(:last_administrator, _role),
    do:
      "That is the last administrator of the platform. " <>
        "Bind ehos.administrator to another person first."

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
        " Their earlier sign-in link no longer works. They can ask for a new one."

      true ->
        " Their earlier sign-in link no longer works. Invite them again to send a new one."
    end
  end
end

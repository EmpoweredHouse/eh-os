defmodule EhosWeb.MyRolesLive do
  @moduledoc """
  Shows the signed-in person's own roles, and lists and makes their agents (D-31, D-37): the Roles
  tab of their account (D-223).

  It needs no capability: it shows only what is the viewer's, and anyone signed in may create an
  agent, which holds nothing until someone who manages bindings binds it a role, never beyond what
  its owner holds. A binding is linked to its application when the viewer may open the
  application's page, and to the application's own pages where its deployment in force there signs
  people in: this is where a person finds the applications they may use.
  """

  use EhosWeb, :live_view

  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents
  import EhosWeb.BindingComponents

  alias Ehos.Agents
  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.RoleBindings

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.account_frame object={@object} email={@current_scope.person.email} active="roles" />

      <.table_card id="my-bindings" title="Your roles" count={@binding_count}>
        <:description>
          This card lists the role bindings of you and your agents, and links the applications that you can open. An agent holds roles in your name, never more than you hold.
          <.docs_link path="architecture/authority/principals.md">Who can act</.docs_link>
        </:description>
        <:empty>
          <span id="no-bindings">
            You hold no roles yet. A person who manages role bindings can give you a role.
          </span>
        </:empty>
        <.table id="my-bindings-list" rows={@streams.bindings}>
          <:col :let={{_id, listed}} label="Role"><.binding_role listed={listed} /></:col>
          <:col :let={{_id, listed}} label="Scope">
            <%= if listed.binding.application_id in @openable do %>
              <.link navigate={~p"/applications/#{listed.binding.application.name}"}>
                <.binding_scope binding={listed.binding} />
              </.link>
            <% else %>
              <.binding_scope binding={listed.binding} />
            <% end %>
          </:col>
          <:col :let={{_id, listed}} label="Held by">{listed.principal}</:col>
          <:col :let={{_id, listed}} label="Open">
            <a
              :if={page(@pages, listed)}
              id={"open-#{listed.binding.id}"}
              href={page(@pages, listed)}
              target="_blank"
              rel="noopener"
            >
              Open
            </a>
          </:col>
        </.table>
      </.table_card>

      <.table_card id="agents" title="Your agents" count={@agent_count}>
        <:description>
          An agent holds only the roles of its role bindings in Your roles. It cannot act yet, because EHOS issues no credential to an agent.
        </:description>
        <:actions>
          <.button
            :if={not @creating_agent?}
            id="new-agent"
            class="btn btn-secondary btn-sm"
            patch={~p"/account/roles?new"}
          >
            New agent
          </.button>
        </:actions>
        <:form :if={@creating_agent?}>
          <.form for={@agent_form} id="agent-form" phx-submit="create_agent" class="space-y-3">
            <.input field={@agent_form[:name]} type="text" label="Name" required />
            <div class="flex items-center gap-3">
              <.button variant="primary" id="create-agent" phx-disable-with="Creating...">
                Create agent
              </.button>
              <.link id="back-to-my-roles" patch={~p"/account/roles"} class="text-sm underline">
                Cancel
              </.link>
            </div>
          </.form>
        </:form>
        <:empty>
          <span id="no-agents">
            No agents. An agent shows here when you create it with New agent.
          </span>
        </:empty>
        <.table id="my-agents" rows={@streams.agents}>
          <:col :let={{_id, agent}} label="Name">{agent.name}</:col>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:creating_agent?, false)
     |> stream_configure(:bindings, dom_id: &"my-bindings-#{&1.binding.id}")
     |> stream_configure(:agents, dom_id: &"my-agents-#{&1.id}")}
  end

  # `?new` opens a new agent's form under the head of the card of the agents, afresh each time,
  # above the lists, which are read whenever the page is shown.
  @impl true
  def handle_params(params, _uri, socket) do
    creating? = Map.has_key?(params, "new")
    title = if creating?, do: "New agent", else: "My roles"
    scope = socket.assigns.current_scope
    bindings = RoleBindings.list_own_bindings(scope)
    agents = Agents.list_agents(scope)

    {:noreply,
     socket
     |> assign(creating_agent?: creating?, page_title: title)
     |> assign(:agent_form, to_form(Agents.change_agent()))
     |> assign(:openable, openable(scope.person, bindings))
     |> assign(:pages, pages(bindings))
     |> assign(binding_count: length(bindings), agent_count: length(agents))
     |> stream(:bindings, bindings, reset: true)
     |> stream(:agents, agents, reset: true)}
  end

  # The applications' own pages, for the person's own roles in an application that still has them
  # (D-82): an agent's binding, or a platform role at an application, signs the person in nowhere.
  defp pages(bindings) do
    Deployments.pages(
      for %{binding: binding, kind: :person, gone?: false} <- bindings,
          binding.environment_id,
          not String.starts_with?(binding.role, "ehos."),
          do: {binding.application_id, binding.environment_id}
    )
  end

  defp page(pages, %{kind: :person, gone?: false, binding: binding}) do
    if String.starts_with?(binding.role, "ehos."),
      do: nil,
      else: Map.get(pages, {binding.application_id, binding.environment_id})
  end

  defp page(_pages, _listed), do: nil

  # The applications whose page the viewer may open: an application's role alone does not.
  defp openable(person, bindings) do
    held = Authority.scopes(person, "ehos.application.register")

    for %{binding: %{application_id: application_id}} <- bindings,
        application_id,
        Enum.any?(held, &Applications.within_application?(&1, application_id)),
        into: MapSet.new(),
        do: application_id
  end

  @impl true
  def handle_event("create_agent", params, socket) do
    # D-39: only a string reaches the decision. A crafted event can send anything as the name, or
    # none, which is refused, and recorded, as a name left blank.
    name =
      case params do
        %{"agent" => %{"name" => name}} when is_binary(name) -> name
        _malformed -> ""
      end

    case Agents.create_agent(socket.assigns.current_scope, name) do
      {:ok, agent} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "You created the agent #{agent.name}. It holds no role until a person who manages role bindings gives it one."
         )
         |> push_patch(to: ~p"/account/roles")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :agent_form, to_form(%{changeset | action: :insert}))}

      {:error, :too_many_agents} ->
        {:noreply, put_flash(socket, :error, refusal(:too_many_agents))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Sign in to create an agent.")}
    end
  end

  @doc """
  The sentence for a refused agent: the page's, and EHOS's API's for the same reason
  (`docs/refusals.md`).
  """
  @spec refusal(:too_many_agents) :: String.t()
  def refusal(:too_many_agents),
    do:
      "You cannot create an agent. You have #{Agents.max_agents()} agents, the maximum for a person."
end

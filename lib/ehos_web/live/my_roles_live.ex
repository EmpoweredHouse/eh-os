defmodule EhosWeb.MyRolesLive do
  @moduledoc """
  The signed-in person's own roles, and their agents (D-31, D-37).

  It needs no capability: it shows only what is the viewer's, and anyone signed in may create an
  agent, which holds nothing until someone who manages bindings binds it a role, never beyond what
  its owner holds (FM-18). A binding is linked to its application when the viewer may open the
  application's page, and to the application's own pages where its deployment in force there signs
  people in (D-82): this is where a person finds the applications they may use.
  """

  use EhosWeb, :live_view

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
      <.header :if={@creating_agent?}>
        New agent
        <:subtitle>
          An agent acts in your name, with the roles bound to it.
          <.link id="back-to-my-roles" patch={~p"/me"} class="underline">Back to my roles</.link>
        </:subtitle>
      </.header>

      <.form
        :if={@creating_agent?}
        for={@agent_form}
        id="agent-form"
        phx-submit="create_agent"
      >
        <.input field={@agent_form[:name]} type="text" label="Its name" required />
        <.button variant="primary" id="create-agent" phx-disable-with="Creating...">
          Create agent
        </.button>
      </.form>

      <.header :if={not @creating_agent?}>
        My roles
        <:subtitle>
          The roles bound to you and to your agents, and where they hold, with the applications you
          may open. An agent is bound roles in your name, never beyond what you hold; it is issued
          no credential yet, so it does not act.
          <.docs_link path="architecture/authority/principals.md">Who can act</.docs_link>
        </:subtitle>
      </.header>

      <.table :if={not @creating_agent?} id="my-bindings" rows={@streams.bindings}>
        <:col :let={{_id, listed}} label="Held by">{listed.principal}</:col>
        <:col :let={{_id, listed}} label="Role"><.binding_role listed={listed} /></:col>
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
        <:col :let={{_id, listed}} label="Scope">
          <%= if listed.binding.application_id in @openable do %>
            <.link navigate={~p"/applications/#{listed.binding.application.name}"}>
              <.binding_scope binding={listed.binding} />
            </.link>
          <% else %>
            <.binding_scope binding={listed.binding} />
          <% end %>
        </:col>
        <:empty>
          <span id="no-bindings">
            You hold no roles yet. Someone who manages bindings can bind you one.
          </span>
        </:empty>
      </.table>

      <%!-- D-110: the GitHub account one's CI runs are attributed to. --%>
      <.link
        :if={not @creating_agent?}
        id="my-github-accounts"
        navigate={~p"/github-accounts"}
        class="text-sm underline"
      >
        My GitHub accounts
      </.link>

      <.section :if={not @creating_agent?} id="agents" title="My agents">
        <:actions>
          <.button id="new-agent" class="btn btn-secondary btn-sm" patch={~p"/me?new"}>
            New agent
          </.button>
        </:actions>
        <:description>
          The agents you created to act in your name, each with only the roles bound to it above.
        </:description>
        <.table id="my-agents" rows={@streams.agents}>
          <:col :let={{_id, agent}} label="Name">{agent.name}</:col>
          <:empty>
            <span id="no-agents">
              You have no agents yet. An agent acts in your name, with the roles bound to it.
            </span>
          </:empty>
        </.table>
      </.section>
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

  # `?new` opens a new agent's form in place of the lists, afresh each time. The lists are read
  # whenever they are shown: what was streamed to them while the form stood in their place is gone.
  @impl true
  def handle_params(params, _uri, socket) do
    creating? = Map.has_key?(params, "new")
    title = if creating?, do: "New agent", else: "My roles"
    socket = assign(socket, creating_agent?: creating?, page_title: title)

    if creating? do
      {:noreply, assign(socket, :agent_form, to_form(Agents.change_agent()))}
    else
      scope = socket.assigns.current_scope
      bindings = RoleBindings.list_own_bindings(scope)

      {:noreply,
       socket
       |> assign(:openable, openable(scope.person, bindings))
       |> assign(:pages, pages(bindings))
       |> stream(:bindings, bindings, reset: true)
       |> stream(:agents, Agents.list_agents(scope), reset: true)}
    end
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
         |> put_flash(:info, "Created #{agent.name}. It holds nothing until it is bound a role.")
         |> push_patch(to: ~p"/me")}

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
    do: "You have #{Agents.max_agents()} agents already, the most a person may have."
end

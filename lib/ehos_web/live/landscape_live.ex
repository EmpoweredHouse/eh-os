defmodule EhosWeb.LandscapeLive do
  @moduledoc """
  Draws an environment's landscape (D-123): its applications as one system, a box for each domain
  whose document an active deployment carried, empty where it publishes and subscribes to nothing,
  a dashed one for an application whose active deployment carried none, which leads to its page,
  and between the boxes each name an event is published under, drawn by ehos_contract_graph's
  canvas from `Ehos.Deployments.landscape_of_environment/2`; beside it, what the picture leaves
  out, with how many applications running there the reader may not see, and each application named
  leads to its page. A box's domain, and a contract in it, opens on the page of the deployment it
  is drawn from (`EhosWeb.DeploymentGraphLive`).

  It is a page of the console's menu, `/landscape`: `environment` names the environment,
  which a reader who may read the landscape of several chooses there, and `application` the
  application whose box it opens at, selected, as an application's tab links to it. The
  environment's own address, `/environments/:name/landscape`, leads here.

  Open to whoever may read the landscape there, as `GET /api/v1/environments/:name/landscape` is
  (`Ehos.Deployments.landscape_environment/2`): someone who holds `ehos.application.deploy` or
  `ehos.application.register` for an application there. Someone who holds neither
  anywhere is refused by `EhosWeb.Authorize` first, as on any console page; someone who holds one
  elsewhere is sent to the home page, and the refusal is recorded as `deployment.read`, as the
  API's is. The landscape is joined once the page is connected, not for the first render, and is
  held by the page's process while it is open, never stored.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.deploy", "ehos.application.register"],
    scope: :anywhere

  alias Ehos.Deployments

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <%!-- D-223: the map of an environment, with a switcher to the others the reader may read. --%>
      <.object_header
        title={if(@environment, do: "The landscape of #{@environment.name}", else: "Landscape")}
        switcher={switcher(@environments, @environment)}
      />
      <p id="landscape-explained" class="text-sm text-fg-secondary">
        The landscape shows the applications in this environment that you can see. A line joins
        an application that publishes an event to each application that subscribes to it. The
        latest active deployment of each application declares these events.
        <.docs_link path="architecture/system/landscape.md">
          The landscape of applications
        </.docs_link>
      </p>

      <p :if={@environments == []} id="landscape-none" class="text-sm text-fg-secondary">
        {refusal(:none, nil)}
      </p>

      <.form
        :if={length(@environments) > 1 or (is_nil(@environment) and @environments != [])}
        for={@picker}
        id="landscape-environment-form"
        phx-change="environment"
        class="mb-6 max-w-xs"
      >
        <.input
          field={@picker[:environment]}
          id="landscape-environment"
          type="select"
          label="Environment"
          prompt="Choose an environment"
          options={Enum.map(@environments, & &1.name)}
        />
      </.form>

      <%= cond do %>
        <% is_nil(@environment) and @environments == [] -> %>
        <% is_nil(@environment) -> %>
          <p id="landscape-choose" class="text-sm text-fg-secondary">
            Choose an environment to see its landscape.
          </p>
        <% is_nil(@landscape) -> %>
          <p id="landscape-loading" class="text-sm text-fg-secondary">
            EHOS loads the landscape…
          </p>
        <% @landscape.drawn == [] -> %>
          <p id="landscape-empty" class="text-sm text-fg-secondary">
            No applications to draw. An application that you can see shows here when it has an
            active deployment in this environment.
          </p>
        <% true -> %>
          <section id="landscape" class="space-y-2">
            <.live_component
              module={EhosContract.GraphRenderer.Canvas}
              id="landscape-canvas"
              document={@landscape.landscape}
              view={:landscape}
              link={opener(@landscape.deployments)}
              select={EhosContract.GraphRenderer.Landscape.box(@landscape.landscape, @application)}
            />
            <p id="landscape-drawn" class="text-sm text-fg-secondary">
              Drawn applications: <.application_links names={@landscape.drawn} />
            </p>
          </section>
      <% end %>

      <section
        :if={@landscape && @landscape.events != []}
        id="landscape-events"
        class="mt-8 space-y-4"
      >
        <h2 class="text-base font-semibold">Events</h2>
        <p class="text-sm text-fg-secondary">
          The events that the applications you can see publish here, and the applications that
          read them. A person approves each event and each subscription for this environment.
          An event that is only declared is in the description of a contract, and nobody approved
          it here.
        </p>
        <div
          :for={publisher <- @landscape.events}
          id={"landscape-events-#{publisher.application}"}
          class="space-y-2 text-sm"
        >
          <h3 class="font-medium">
            <.link navigate={~p"/applications/#{publisher.application}"}>
              {publisher.application}
            </.link>
          </h3>
          <ul class="space-y-2">
            <li
              :for={publication <- publisher.publications}
              id={"landscape-event-#{publication.name}"}
              data-state={publication.state}
            >
              <code>{publication.name}</code>: {state(publication.state)}
              <span :if={publication.fields != nil}>
                Fields: {fields(publication.fields)}.
              </span>
              <span :if={publication.idempotent_on not in [nil, []]}>
                A repeat is recognised by {Enum.join(publication.idempotent_on, ", ")}.
              </span>
              <span :if={publication.readers != []}>
                Read by <span
                  :for={{reader, index} <- Enum.with_index(publication.readers)}
                  id={"landscape-event-#{publication.name}-reader-#{reader.application}"}
                  data-state={reader.state}
                >
                  <.link navigate={~p"/applications/#{reader.application}"}>{reader.application}</.link>
                  ({reader_state(reader.state)}){if index < length(publication.readers) - 1, do: ","}
                </span>.
              </span>
              <%!-- D-137 as D-41 amends it: how many, never which. --%>
              <span
                :if={publication.hidden_readers > 0}
                id={"landscape-event-#{publication.name}-hidden"}
                data-count={publication.hidden_readers}
              >
                {hidden_readers(publication.hidden_readers)}
              </span>
            </li>
          </ul>
        </div>
      </section>

      <section :if={@landscape} id="landscape-beside" class="mt-8 space-y-3 text-sm">
        <p :if={@landscape.no_active_deployment != []} id="landscape-no-active">
          EHOS does not draw an application that has no active deployment here:
          <.application_links names={@landscape.no_active_deployment} />
        </p>
        <p
          :for={unread <- @landscape.unread_versions}
          id={"landscape-unread-#{unread.application}"}
        >
          <.link navigate={~p"/applications/#{unread.application}"}>{unread.application}</.link>
          sent graph documents of version {Enum.join(unread.versions, ", ")}.
          <%!-- #1078: where they were all it sent, they are why its box is one nothing describes. --%>
          {unread(undescribed?(@landscape, unread.application))} EHOS draws them when {unread.application} deploys again to a version of EHOS that
          reads them.
        </p>
        <%!-- D-137: how many are left out for this reader, and never which. --%>
        <p :if={@landscape.hidden_applications > 0} id="landscape-hidden">
          {hidden(@landscape.hidden_applications)}
          <.link id="landscape-hidden-roles" navigate={~p"/account/roles"}>My roles</.link>
          lists the roles that you hold.
        </p>
      </section>
    </Layouts.app>
    """
  end

  defp state(:in_force), do: "in the current version here."
  defp state(:declared), do: "declared only. Nobody approved it here."

  defp reader_state(:granted), do: "granted"
  defp reader_state(:declared), do: "declared only"

  defp fields([]), do: "none"
  defp fields(fields), do: Enum.join(fields, ", ")

  defp hidden_readers(1),
    do: "1 application that you cannot see is granted this event."

  defp hidden_readers(count),
    do: "#{count} applications that you cannot see are granted this event."

  defp unread(true), do: "This version of EHOS does not read them, so its box shows no domain."
  defp unread(false), do: "This version of EHOS does not read them."

  defp hidden(1),
    do:
      "You cannot see 1 application that runs here, so EHOS does not draw it. " <>
        "To see it, ask a person who manages role bindings for a role on it."

  defp hidden(count),
    do:
      "You cannot see #{count} applications that run here, so EHOS does not draw them. " <>
        "To see them, ask a person who manages role bindings for a role on them."

  # D-134 (#890): a box's domain, or a contract in it, opens on the page of the deployment the box
  # is drawn from; the box of an application nothing describes, on the application's page (#1078).
  defp opener(deployments) do
    fn
      application, nil, nil ->
        if Map.has_key?(deployments, application), do: ~p"/applications/#{application}"

      application, module, contract ->
        case deployments do
          %{^application => id} -> graph_path(application, id, module, contract)
          _none -> nil
        end
    end
  end

  defp graph_path(application, id, module, contract) do
    at = if contract, do: "contract:" <> contract
    query = Enum.reject([domain: module, at: at], &is_nil(elem(&1, 1)))
    ~p"/applications/#{application}/deployments/#{id}/graph?#{query}"
  end

  # An application the landscape has a box for that nothing describes (#1078).
  defp undescribed?(%{landscape: %{"nodes" => nodes}}, application),
    do: Enum.any?(nodes["application"] || [], &(&1["application"] == application))

  attr :names, :list, required: true

  defp application_links(assigns) do
    ~H"""
    <%!-- The comma ends the name before it: the space between two spans comes after it. --%>
    <span :for={{name, index} <- Enum.with_index(@names)}>
      <.link
        id={"landscape-application-#{name}"}
        navigate={~p"/applications/#{name}"}
      >{name}</.link>{if index < length(@names) - 1, do: ","}
    </span>
    """
  end

  # The other environments whose landscape the reader may read, production first.
  defp switcher(_environments, nil), do: nil

  defp switcher(environments, environment) do
    item = &%{id: &1.name, label: &1.name, to: ~p"/landscape?#{[environment: &1.name]}"}

    %{
      sections:
        for(
          {label, type} <- [{"Production", :production}, {"Other environments", nil}],
          items =
            for(
              other <- environments,
              if(type, do: other.type == type, else: other.type != :production),
              do: item.(other)
            ),
          items != [],
          do: {label, items}
        ),
      current: environment.name
    }
  end

  # The environment's own address, from before the page was in the menu (#1079).
  @impl true
  def mount(%{"name" => name} = params, _session, socket) do
    query =
      [environment: name] ++
        if(is_binary(params["application"]), do: [application: params["application"]], else: [])

    {:ok, push_navigate(socket, to: ~p"/landscape?#{query}")}
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Landscape")
     |> assign(:environments, Deployments.landscape_environments(socket.assigns.current_scope))
     |> assign(environment: nil, application: nil, landscape: nil)}
  end

  @impl true
  def handle_params(%{"environment" => name} = params, _uri, socket)
      when is_binary(name) and name != "" do
    case Deployments.landscape_environment(socket.assigns.current_scope, name) do
      {:ok, environment, held} ->
        # The first render only says the page is there: the join is done once, when it connects.
        landscape =
          if connected?(socket),
            do: Deployments.landscape_of_environment({:held, held}, environment)

        {:noreply,
         socket
         |> assign(:page_title, "Landscape of #{environment.name}")
         |> assign(:environment, environment)
         |> assign(:application, params["application"])
         |> assign(:landscape, landscape)
         |> assign(:picker, to_form(%{"environment" => environment.name}))}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, refusal(:not_found, name))
         |> redirect(to: ~p"/")}

      {:error, :forbidden} ->
        {:noreply,
         socket
         |> put_flash(:error, refusal(:forbidden, name))
         |> redirect(to: ~p"/")}
    end
  end

  # No environment named, or none by its name: the only one the reader may read, or the choice.
  def handle_params(_params, _uri, socket) do
    case socket.assigns.environments do
      [only] ->
        {:noreply, push_patch(socket, to: ~p"/landscape?#{[environment: only.name]}")}

      _several ->
        {:noreply,
         assign(socket,
           page_title: "Landscape",
           environment: nil,
           application: nil,
           landscape: nil,
           picker: to_form(%{"environment" => ""})
         )}
    end
  end

  @impl true
  def handle_event("environment", %{"environment" => ""}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/landscape")}

  def handle_event("environment", %{"environment" => name}, socket) when is_binary(name),
    do: {:noreply, push_patch(socket, to: ~p"/landscape?#{[environment: name]}")}

  def handle_event("environment", _params, socket), do: {:noreply, socket}

  @doc """
  The sentence for a landscape refused for `reason`, of the environment named `name`, or of every
  environment (`:none`): the page's, and EHOS's API's for the same reason
  (`EhosWeb.LandscapeController`).
  """
  @spec refusal(:none | :not_found | :forbidden, String.t() | nil) :: String.t()
  def refusal(:none, _name),
    do:
      "You cannot read the landscape of an environment. No environment has an application that " <>
        "you can deploy or register."

  def refusal(:not_found, name), do: "EHOS has no environment named #{name}. Check the name."

  def refusal(:forbidden, name),
    do:
      "You cannot read the landscape of #{name}. You need ehos.application.deploy or " <>
        "ehos.application.register there. Ask a person who manages role bindings for a " <>
        "role that grants one of them."
end

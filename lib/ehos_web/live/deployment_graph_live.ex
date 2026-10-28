defmodule EhosWeb.DeploymentGraphLive do
  @moduledoc """
  A deployment's domain, drawn from the graph documents it carried (D-134, #890): its contracts and
  process modules, and from there a contract's commands, events, rules, read models and queries, a
  unit's lifecycle and a process module's stages, by eh_os_contract_graph's explorer, the component
  the application's own dashboard draws with, with none of the log's numbers.

  `?domain=` names the domain by its module, the first the deployment carried when it is left
  out; `?at=contract:<id>` or `?at=process:<id>` is where the explorer starts. The landscape's
  boxes lead here for the deployment each is drawn from, and so does the deployment in force on
  an application's page.

  Open to whoever may see the application in that deployment's environment, as its box in the
  landscape is (`Ehos.Deployments.graph_deployment/3`). An id that is no deployment of that
  application and one the reader may not see are answered alike, by the home page with the same
  words. Someone who holds neither capability anywhere is refused by `EhosWeb.Authorize` first, as
  on any console page.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.deploy", "ehos.application.register"],
    scope: :anywhere

  alias Ehos.Deployments
  alias Ehos.Landscape

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        <%= if @domain_name do %>
          The domain {@domain_name} of {@application.name}
        <% else %>
          {@application.name}
        <% end %>
        <:subtitle>
          The contracts and process modules this deployment to
          <.link navigate={
            ~p"/landscape?#{[environment: @environment.name, application: @application.name]}"
          }>
            {@environment.name}
          </.link>
          declared, as its graph documents describe them: what each contract records and answers,
          and how its processes run. Nothing here says what happened; the application's own
          dashboard adds that from its log.
          <.docs_link path="architecture/system/landscape.md">
            The landscape of applications
          </.docs_link>
        </:subtitle>
      </.header>

      <section id="graph-deployment" class="mb-6 space-y-2 text-sm">
        <p id="graph-deployment-shown">
          Deployment <span class="font-mono text-xs">{@deployment.id}</span>
          of <.link navigate={~p"/applications/#{@application.name}"}>{@application.name}</.link>, {@deployment.state}.
        </p>
        <p :if={@later} id="graph-later-active">
          A later deployment is active in {@environment.name}: <.link
            id="graph-later-link"
            navigate={~p"/applications/#{@application.name}/deployments/#{@later.id}/graph"}
          >
            draw that one
          </.link>.
        </p>
        <p :if={length(@domains) > 1} id="graph-domains">
          Its domains:
          <span :for={{domain, index} <- Enum.with_index(@domains)}>
            {if index > 0, do: ", "}<.link
              id={"graph-domain-#{domain.domain}"}
              patch={domain_path(@application, @deployment, domain.module)}
            >{domain.domain}</.link>
          </span>
        </p>
        <p :if={@not_carried != []} id="graph-not-carried">
          Not drawn, since this deployment did not carry their graph documents: {Enum.join(
            @not_carried,
            ", "
          )}. Opening one says it could not be loaded.
        </p>
      </section>

      <%!-- #890, the user's walk-through: the picture is read by clicking into it, which nothing
      on the canvas says. --%>
      <section :if={@module} id="graph-how" class="mb-4 text-sm text-fg-secondary">
        <p>
          The picture starts at the domain's contracts. Click a contract, then
          <strong>Open this contract</strong>
          in the panel beside the picture, to see its units, commands, events, read models and
          queries; there, click a unit and <strong>Open this unit</strong>
          for its lifecycle. The path above the picture goes back up, and <strong>Processes</strong>
          beside the domain in it shows the domain's process modules the same way. The panel says
          each in the client's words; <strong>Technical details</strong>
          at its top unfolds what the code says of it.
        </p>
      </section>

      <%= if @module do %>
        <.live_component
          module={EhOsContract.GraphRenderer.Explorer}
          id={"graph-explorer-#{@module}"}
          domain={@module}
          at={@at}
          loader={{EhosWeb.DeploymentGraphLoader, @deployment.id}}
        />
      <% else %>
        <p id="graph-none" class="text-sm text-fg-secondary">
          This deployment carried no domain's graph document, so there is nothing to draw.
        </p>
      <% end %>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"name" => name, "id" => id}, _session, socket) do
    case Deployments.graph_deployment(socket.assigns.current_scope, name, id) do
      {:ok, deployment, later} ->
        {:ok,
         socket
         |> assign(:page_title, "#{deployment.application.name}'s contracts")
         |> assign(:deployment, deployment)
         |> assign(:application, deployment.application)
         |> assign(:environment, deployment.environment)
         |> assign(:later, later)
         |> assign(:index, Landscape.index(deployment.id))
         |> assign(:not_carried_by_module, %{})}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, "There is no such deployment you may see.")
         |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    index = socket.assigns.index
    domains = for %{kind: "domain"} = entry <- index, do: entry

    domain =
      Enum.find(domains, &(&1.module == params["domain"])) || List.first(domains)

    {:noreply,
     socket
     |> assign(:domains, domains)
     |> assign(:module, domain && domain.module)
     |> assign(:domain_name, domain && domain.domain)
     |> assign(:at, at(params["at"], index, domain))
     |> not_carried(domain)}
  end

  # Where the explorer starts: a contract or a process module of the domain the deployment
  # carried a document of, and otherwise the domain.
  defp at(at, index, %{module: module}) when is_binary(at) do
    with [kind, name] when kind in ["contract", "process"] <- String.split(at, ":", parts: 2),
         true <- Enum.any?(index, &(&1.kind == kind and &1.name == name and &1.module == module)) do
      {String.to_existing_atom(kind), name}
    else
      _other -> nil
    end
  end

  defp at(_at, _index, _domain), do: nil

  # The contracts and process modules the domain's document names, of which the deployment carried
  # no document: read once for each domain while the page is open, and only once it is connected,
  # since the first render is replaced at once.
  defp not_carried(socket, nil), do: assign(socket, :not_carried, [])

  defp not_carried(socket, %{module: module}) do
    %{deployment: deployment, index: index, not_carried_by_module: known} = socket.assigns

    cond do
      Map.has_key?(known, module) ->
        assign(socket, :not_carried, known[module])

      connected?(socket) ->
        names = not_carried_names(deployment, index, module)

        socket
        |> assign(:not_carried_by_module, Map.put(known, module, names))
        |> assign(:not_carried, names)

      true ->
        assign(socket, :not_carried, [])
    end
  end

  defp not_carried_names(deployment, index, module) do
    case Landscape.document(deployment.id, {:domain, module}) do
      {:ok, document} ->
        carried =
          MapSet.new(
            for %{module: ^module, kind: kind, name: name} <- index, name, do: {kind, name}
          )

        for kind <- ["contract", "process"],
            %{"name" => name} when is_binary(name) <- get_in(document, ["nodes", kind]) || [],
            not MapSet.member?(carried, {kind, name}),
            do: name

      :error ->
        []
    end
  end

  defp domain_path(application, deployment, module),
    do:
      ~p"/applications/#{application.name}/deployments/#{deployment.id}/graph?#{[domain: module]}"
end

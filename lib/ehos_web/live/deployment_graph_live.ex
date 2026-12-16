defmodule EhosWeb.DeploymentGraphLive do
  @moduledoc """
  Draws a deployment's domain from the graph documents it carried (D-134): its contracts and
  process modules, and from there a contract's commands, events, rules, read models and queries, a
  unit's lifecycle and a process module's stages, by ehos_contract_graph's explorer, the
  component the application's own dashboard draws with, with none of the log's numbers.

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
      <%!-- D-239: the application's header; the deployment's line under the tabs leads back to
           the environment it is in. --%>
      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]} />
      <.object_tabs :if={@object} tabs={@object.tabs} active="environments" />
      <.level_header
        title={level_title(@domain_name)}
        back={
          {@environment.name,
           ~p"/applications/#{@application.name}/environments/#{@environment.name}"}
        }
      />
      <p id="graph-explained" class="text-sm text-fg-secondary">
        The contracts and process modules that this deployment to {@environment.name} declared.
        <.link navigate={
          ~p"/landscape?#{[environment: @environment.name, application: @application.name]}"
        }>
          The landscape of {@environment.name}
        </.link>
        shows the other applications there. A contract shows what it records and what it answers. A process module shows
        how its process runs. This page does not show what occurred. The dashboard of the
        application shows that, from the log of the application.
        <.docs_link path="architecture/system/landscape.md">
          The landscape of applications
        </.docs_link>
      </p>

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
            show its contracts
          </.link>.
        </p>
        <p :if={length(@domains) > 1} id="graph-domains">
          Domains of this deployment:
          <span :for={{domain, index} <- Enum.with_index(@domains)}>
            {if index > 0, do: ", "}<.link
              id={"graph-domain-#{domain.domain}"}
              patch={domain_path(@application, @deployment, domain.module)}
            >{domain.domain}</.link>
          </span>
        </p>
        <p :if={@not_carried != []} id="graph-not-carried">
          This deployment carried no graph document for {Enum.join(@not_carried, ", ")}, so EHOS
          does not draw them. If you open one, the page says that EHOS cannot load it.
        </p>
      </section>

      <%!-- #890, the user's walk-through: the picture is read by clicking into it, which nothing
      on the canvas says. --%>
      <section :if={@module} id="graph-how" class="mb-4 text-sm text-fg-secondary">
        <p>
          The picture starts at the contracts of the domain. To see the units, commands, events,
          read models and queries of a contract, click the contract. Then select
          <strong>Open this contract</strong>
          in the panel beside the picture. To see the lifecycle of a unit, click the unit and select <strong>Open this unit</strong>. To go back up, use the path above the picture. To see
          the process modules of the domain, select <strong>Processes</strong>
          beside the domain in that path. The panel describes each item in the words of the
          client. To see what the code says, open <strong>Technical details</strong>
          at the top of the panel.
        </p>
      </section>

      <%= if @module do %>
        <.live_component
          module={EhosContract.GraphRenderer.Explorer}
          id={"graph-explorer-#{@module}"}
          domain={@module}
          at={@at}
          loader={{EhosWeb.DeploymentGraphLoader, @deployment.id}}
        />
      <% else %>
        <p id="graph-none" class="text-sm text-fg-secondary">
          No contracts to draw. This deployment carried no graph document of a domain.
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
         |> assign(:deployment, deployment)
         |> assign(:application, deployment.application)
         # D-223: the frame of the application, while the page keeps its own refusal.
         |> assign(:object, object(socket, deployment.application))
         |> assign(:environment, deployment.environment)
         |> assign(:later, later)
         |> assign(:index, Landscape.index(deployment.id))
         |> assign(:not_carried_by_module, %{})}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(
           :error,
           "EHOS does not find this deployment, or you cannot see it. " <>
             "Open the application and choose a deployment there."
         )
         |> redirect(to: ~p"/")}
    end
  end

  defp object(socket, application) do
    {held, _socket} = EhosWeb.Authorize.held(socket)
    EhosWeb.Objects.application_object(socket.assigns.current_scope.person, held, application)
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
     |> assign(
       :page_title,
       "#{level_title(domain && domain.domain)} · #{socket.assigns.application.name}"
     )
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

  # The name of the page under the tab Environments, in its line and in the browser's title.
  defp level_title(nil), do: "Contracts of the deployment"
  defp level_title(domain_name), do: "The domain #{domain_name}"
end

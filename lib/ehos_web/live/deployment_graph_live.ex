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
        {@application.name} · {@domain_name || "no domain"}
        <:subtitle>
          The contracts and process modules this deployment to
          <.link navigate={~p"/environments/#{@environment.name}/landscape"}>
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
              patch={graph_path(@application, @deployment, domain.module, nil)}
            >{domain.domain}</.link>
          </span>
        </p>
        <p :if={@not_carried != []} id="graph-not-carried">
          The domain names these, whose graph documents this deployment did not carry, so they are
          not drawn: {Enum.join(@not_carried, ", ")}.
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
         |> assign(:index, Landscape.index(deployment.id))}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, "#{name} has no such deployment you may see.")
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
     |> assign(:not_carried, not_carried(socket.assigns.deployment, index, domain))}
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
  # no document.
  defp not_carried(_deployment, _index, nil), do: []

  defp not_carried(deployment, index, %{module: module}) do
    case Landscape.document(deployment.id, {:domain, module}) do
      {:ok, document} ->
        carried = MapSet.new(for %{module: ^module, name: name} <- index, name, do: name)

        for kind <- ["contract", "process"],
            %{"name" => name} when is_binary(name) <- get_in(document, ["nodes", kind]) || [],
            not MapSet.member?(carried, name),
            do: name

      :error ->
        []
    end
  end

  defp graph_path(application, deployment, module, at),
    do:
      ~p"/applications/#{application.name}/deployments/#{deployment.id}/graph?#{Enum.reject([domain: module, at: at], &is_nil(elem(&1, 1)))}"
end

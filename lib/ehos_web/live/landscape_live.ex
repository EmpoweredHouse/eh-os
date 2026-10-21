defmodule EhosWeb.LandscapeLive do
  @moduledoc """
  An environment's landscape (D-123, #799): its applications as one system, a box for each domain
  that publishes or subscribes, and between the boxes each name a fact is published under, drawn
  by eh_os_contract_graph's canvas from `Ehos.Landscape.of_environment/2`; beside it, what the
  picture leaves out, and each application named leads to its page.

  Open to whoever may read the landscape there, as `GET /api/v1/environments/:name/landscape` is
  (`Ehos.Deployments.landscape_environment/2`): someone who holds `ehos.application.deploy` or
  `ehos.application.register` for an application there, by D-98's rule. Anyone else is sent to the
  home page, and the refusal is recorded as `deployment.read`, as the API's is. The landscape is
  joined when the page mounts, and kept nowhere.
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
        The landscape of {@environment.name}
        <:subtitle>
          The applications here you may see, joined where one publishes a fact another subscribes
          to, as their latest active deployments declare it.
          <.docs_link path="architecture/system/landscape.md">
            The landscape of applications
          </.docs_link>
        </:subtitle>
      </.header>

      <%= if @drawn == [] do %>
        <p id="landscape-empty" class="text-sm text-fg-secondary">
          Nothing here is drawn: no application you may see has an active deployment that
          declares a fact it publishes or subscribes to.
        </p>
      <% else %>
        <section id="landscape" class="space-y-2">
          <.live_component
            module={EhOsContract.GraphRenderer.Canvas}
            id="landscape-canvas"
            document={@landscape.landscape}
            view={:landscape}
          />
          <p id="landscape-drawn" class="text-sm text-fg-secondary">
            Drawn: <.application_links names={@drawn} />
          </p>
        </section>
      <% end %>

      <section id="landscape-beside" class="mt-8 space-y-3 text-sm">
        <p :if={@landscape.no_active_deployment != []} id="landscape-no-active">
          No active deployment here, so not drawn:
          <.application_links names={@landscape.no_active_deployment} />
        </p>
        <p :if={@landscape.no_documents != []} id="landscape-no-documents">
          Their active deployment sent no graph documents, so not drawn:
          <.application_links names={@landscape.no_documents} />
        </p>
        <p
          :for={unread <- @landscape.unread_versions}
          id={"landscape-unread-#{unread.application}"}
        >
          <.link navigate={~p"/applications/#{unread.application}"}>{unread.application}</.link>
          sent graph documents of version {Enum.join(unread.versions, ", ")}, which this EHOS does
          not read; they are drawn once its pipeline deploys again to an EHOS that reads them.
        </p>
        <p :if={@landscape.quiet_domains != []} id="landscape-quiet">
          Publishing and subscribing to nothing, so without a box:
          <span :for={{quiet, index} <- Enum.with_index(@landscape.quiet_domains)}>
            {if index > 0, do: ", "}{quiet.application} · {quiet.domain}
          </span>
        </p>
      </section>
    </Layouts.app>
    """
  end

  attr :names, :list, required: true

  defp application_links(assigns) do
    ~H"""
    <span :for={{name, index} <- Enum.with_index(@names)}>
      {if index > 0, do: ", "}<.link
        id={"landscape-application-#{name}"}
        navigate={~p"/applications/#{name}"}
      >{name}</.link>
    </span>
    """
  end

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Deployments.landscape_environment(socket.assigns.current_scope, name) do
      {:ok, environment, held} ->
        landscape = Landscape.of_environment({:held, held}, environment)

        {:ok,
         socket
         |> assign(:page_title, "Landscape of #{environment.name}")
         |> assign(:environment, environment)
         |> assign(:landscape, landscape)
         |> assign(:drawn, drawn(landscape))}

      {:error, :not_found} ->
        {:ok,
         socket |> put_flash(:error, "No environment is named #{name}.") |> redirect(to: ~p"/")}

      {:error, :forbidden} ->
        {:ok,
         socket
         |> put_flash(
           :error,
           "Reading #{name}'s landscape needs ehos.application.deploy or " <>
             "ehos.application.register for an application there."
         )
         |> redirect(to: ~p"/")}
    end
  end

  # The applications with a box, each once, in the order of their boxes.
  defp drawn(%{landscape: %{"nodes" => %{"domain" => domains, "contract" => contracts}}}) do
    boxes = MapSet.new(contracts, & &1["in"])
    for(%{"id" => id} = domain <- domains, id in boxes, do: domain["application"]) |> Enum.uniq()
  end
end

defmodule EhosWeb.LandscapeLive do
  @moduledoc """
  An environment's landscape (D-123, #799): its applications as one system, a box for each domain
  whose document an active deployment carried, empty where it publishes and subscribes to nothing
  (#900), a dashed one for an application whose active deployment carried none, which leads to
  its page (#1078), and between the boxes each name a fact is published under, drawn
  by eh_os_contract_graph's canvas from `Ehos.Landscape.of_environment/2`; beside it, what the
  picture leaves out, with how many applications running there the reader may not see (D-137), and
  each application named leads to its page. A box's domain, and a contract
  in it, opens on the page of the deployment it is drawn from (`EhosWeb.DeploymentGraphLive`,
  D-134).

  Open to whoever may read the landscape there, as `GET /api/v1/environments/:name/landscape` is
  (`Ehos.Deployments.landscape_environment/2`): someone who holds `ehos.application.deploy` or
  `ehos.application.register` for an application there, by D-98's rule. Someone who holds neither
  anywhere is refused by `EhosWeb.Authorize` first, as on any console page; someone who holds one
  elsewhere is sent to the home page, and the refusal is recorded as `deployment.read`, as the
  API's is. The landscape is joined once the page is connected, not for the first render, and is
  held by the page's process while it is open, never stored (#793).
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

      <%= cond do %>
        <% is_nil(@landscape) -> %>
          <p id="landscape-loading" class="text-sm text-fg-secondary">Joining the landscape…</p>
        <% @landscape.drawn == [] -> %>
          <p id="landscape-empty" class="text-sm text-fg-secondary">
            Nothing here is drawn: no application you may see has an active deployment here.
          </p>
        <% true -> %>
          <section id="landscape" class="space-y-2">
            <.live_component
              module={EhOsContract.GraphRenderer.Canvas}
              id="landscape-canvas"
              document={@landscape.landscape}
              view={:landscape}
              link={opener(@landscape.deployments)}
            />
            <p id="landscape-drawn" class="text-sm text-fg-secondary">
              Drawn: <.application_links names={@landscape.drawn} />
            </p>
          </section>
      <% end %>

      <section :if={@landscape} id="landscape-beside" class="mt-8 space-y-3 text-sm">
        <p :if={@landscape.no_active_deployment != []} id="landscape-no-active">
          No active deployment here, so not drawn:
          <.application_links names={@landscape.no_active_deployment} />
        </p>
        <p
          :for={unread <- @landscape.unread_versions}
          id={"landscape-unread-#{unread.application}"}
        >
          <.link navigate={~p"/applications/#{unread.application}"}>{unread.application}</.link>
          <%!-- #1078: where they were all it sent, they are why its box is one nothing describes. --%>
          {if undescribed?(@landscape, unread.application),
            do: "has a box nothing describes: it"} sent graph documents of version {Enum.join(
            unread.versions,
            ", "
          )}, which this EHOS does
          not read; they are drawn once its pipeline deploys again to an EHOS that reads them.
        </p>
        <%!-- D-137: how many are left out for this reader, and never which. --%>
        <p :if={@landscape.hidden_applications > 0} id="landscape-hidden">
          {hidden(@landscape.hidden_applications)}
          <.link id="landscape-hidden-roles" navigate={~p"/me"}>My roles</.link>
          lists the ones you hold.
        </p>
      </section>
    </Layouts.app>
    """
  end

  defp hidden(1),
    do:
      "One application running here is not one you may see, so it is not drawn. " <>
        "A role from an administrator would show it;"

  defp hidden(count),
    do:
      "#{count} applications running here are not ones you may see, so they are not drawn. " <>
        "A role from an administrator would show them;"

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

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Deployments.landscape_environment(socket.assigns.current_scope, name) do
      {:ok, environment, held} ->
        # The first render only says the page is there: the join is done once, when it connects.
        landscape =
          if connected?(socket), do: Landscape.of_environment({:held, held}, environment)

        {:ok,
         socket
         |> assign(:page_title, "Landscape of #{environment.name}")
         |> assign(:environment, environment)
         |> assign(:landscape, landscape)}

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
end

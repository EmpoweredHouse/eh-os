defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  The Overview of an application (D-223, D-230), at `/applications/:name`: where the application
  runs, the first 5 environments the reader may see, and its latest builds for whoever may read
  them. The places are read again when a deployment of the application moves.

  It opens to anyone who holds `ehos.application.register` or `ehos.application.deploy` within the
  application, in the frame of the application (`EhosWeb.ApplicationLive.Frame`). Each other tab
  is a LiveView of its own. An earlier address that chose a tab with a query goes on to the tab's
  address.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Builds, only: [latest_builds: 1, builds_running: 2]
  import EhosWeb.ApplicationLive.Environment, only: [places: 1]
  import EhosWeb.ApplicationLive.Frame

  alias Ehos.Builds
  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Tabs
  alias EhosWeb.Plugs.EarlierAddresses

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="overview"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
      />

      <.places
        id="where-it-runs"
        title="Where it runs"
        application={@application}
        places={@places}
        limit={5}
      />
      <.latest_builds
        :if={@builds?}
        application={@application}
        builds={@builds}
        running={@builds_running}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> Tabs.assign_environments()
     |> Tabs.assign_frame()
     |> Tabs.listen([{:application, socket.assigns.application.id}])
     |> assign(places: [], builds: [], builds_running: %{})}
  end

  @impl true
  # D-230: an earlier query that chose a tab, which a navigation inside the console brings past
  # the endpoint's plug, goes on to the tab's address.
  def handle_params(params, _uri, socket)
      when is_map_key(params, "tab") or is_map_key(params, "environment") do
    %{application: application} = socket.assigns
    query = Map.delete(params, "name")

    case EarlierAddresses.new_address(["applications", application.name], query) do
      nil -> {:noreply, push_patch(socket, to: ~p"/applications/#{application.name}")}
      to -> {:noreply, push_navigate(socket, to: to)}
    end
  end

  # #688: a form's address names no tab, and is the Overview's. #2375: the deployments in force are
  # read once, for the places and the builds.
  def handle_params(%{"set" => set}, _uri, socket) when is_binary(set),
    do: {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}

  def handle_params(_params, _uri, socket) do
    in_force = Deployments.in_force_by_environment(socket.assigns.application.id)

    {:noreply,
     socket
     |> assign(:places, Tabs.places(socket, in_force))
     |> read_latest_builds(in_force)}
  end

  # The Overview shows 5 builds, and links the Promotions tab when there are more: 6 tell it.
  defp read_latest_builds(%{assigns: %{builds?: true}} = socket, in_force) do
    %{current_scope: scope, application: application} = socket.assigns

    case Builds.list(scope, application.name, commits: false, limit: 6) do
      {:ok, builds} ->
        socket
        |> assign(:builds, builds)
        |> assign(:builds_running, builds_running(socket, in_force))

      {:error, _not_theirs} ->
        assign(socket, builds?: false, builds: [])
    end
  end

  defp read_latest_builds(socket, _in_force), do: socket

  @impl true
  # D-223: what runs where, once a deployment of the application moves.
  def handle_info({Deployments, :moved, deployment}, socket) do
    if Tabs.seen?(socket, deployment),
      do: {:noreply, assign(socket, :places, Tabs.places(socket))},
      else: {:noreply, socket}
  end
end

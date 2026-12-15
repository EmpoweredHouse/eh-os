defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  The Overview of an application (D-223, D-230), at `/applications/:name`: a summary that repeats
  no list of another tab. To whoever may read the tab Promotions, what runs in production and what
  waits for a decision; to everyone it lets in, the ephemeral environments, one line each
  (`EhosWeb.ApplicationLive.Summary`). It is read again when a deployment of the application moves
  or a promotion is decided.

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

  import EhosWeb.ApplicationLive.Frame

  alias Ehos.Deployments
  alias Ehos.Promotions
  alias EhosWeb.ApplicationLive.Summary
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
        sentence="This page shows what runs in production, what waits for a decision, and the ephemeral environments."
      />

      <Summary.in_production :if={@overview} application={@application} overview={@overview} />
      <Summary.waiting :if={@overview} application={@application} overview={@overview} />
      <Summary.ephemeral application={@application} places={@places} />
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
     |> listen_promotions()
     |> assign(places: [], overview: nil)}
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

  # #688: a form's address names no tab, and is the Overview's.
  def handle_params(%{"set" => set}, _uri, socket) when is_binary(set),
    do: {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}

  def handle_params(_params, _uri, socket) do
    {:noreply, socket |> assign(:places, Tabs.places(socket)) |> read_overview()}
  end

  # What runs in production and what waits is the tab Promotions' to tell, so it is read for
  # whoever may read that tab, as the tab reads it (D-235).
  defp read_overview(%{assigns: %{builds?: true}} = socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case Promotions.overview(scope, application.name) do
      {:ok, overview} -> assign(socket, :overview, overview)
      {:error, _not_theirs} -> assign(socket, builds?: false, overview: nil)
    end
  end

  defp read_overview(socket), do: assign(socket, :overview, nil)

  defp listen_promotions(%{assigns: %{builds?: true}} = socket) do
    if connected?(socket), do: :ok = Promotions.subscribe(socket.assigns.application.id)
    socket
  end

  defp listen_promotions(socket), do: socket

  @impl true
  # D-223: what runs where, once a deployment of the application moves; production and what waits
  # also move with it, as with a decision on a promotion.
  def handle_info({Deployments, :moved, deployment}, socket) do
    if Tabs.seen?(socket, deployment),
      do: {:noreply, socket |> assign(:places, Tabs.places(socket)) |> read_overview()},
      else: {:noreply, socket}
  end

  def handle_info({Promotions, _what, _it}, socket), do: {:noreply, read_overview(socket)}

  def handle_info({Deployments, _what, _it}, socket), do: {:noreply, socket}
end

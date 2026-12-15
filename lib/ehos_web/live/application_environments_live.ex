defmodule EhosWeb.ApplicationEnvironmentsLive do
  @moduledoc """
  The tab Environments of an application (D-223, D-230), at `/applications/:name/environments`:
  every environment of the application the reader may see, production first, each saying what
  runs there and when an ephemeral one expires, and linking its page
  (`EhosWeb.ApplicationEnvironmentLive`). The list is read again when a deployment of the
  application moves.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Environment, only: [places: 1]
  import EhosWeb.ApplicationLive.Frame

  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Tabs

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="environments"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
        sentence="This page lists the environments you can see, and what runs in each."
      />

      <.places
        id="application-environments"
        title="Environments"
        application={@application}
        places={@places}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> Tabs.assign_environments()
      |> Tabs.assign_frame()
      |> Tabs.listen([{:application, socket.assigns.application.id}])

    {:ok, assign(socket, :places, Tabs.places(socket))}
  end

  @impl true
  # D-223: what runs where, once a deployment of the application moves.
  def handle_info({Deployments, :moved, deployment}, socket) do
    if Tabs.seen?(socket, deployment),
      do: {:noreply, assign(socket, :places, Tabs.places(socket))},
      else: {:noreply, socket}
  end
end

defmodule EhosWeb.ApplicationAccessLive do
  @moduledoc """
  The tab Access of an application (D-32, D-230), at `/applications/:name/access`, for whoever
  holds `ehos.application.register` within the application, where they hold it: the roles of the
  application as the versions of its manifest in force in each environment, and each version with
  its roles in a row of its own under it, as `EhosWeb.ApplicationLive.Roles` shows them. A link
  opens the role bindings for whoever manages them.

  Anyone else goes to the Overview, with no refusal recorded. The tab is read again when a
  deployment of the application moves, since only a deployment puts a version in force.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Frame
  import EhosWeb.ApplicationLive.Roles

  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Tabs
  alias EhosWeb.Authorize

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="access"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
        sentence={
          if(@application.kind == :service,
            do: "This page shows the versions of the utility service in each environment.",
            else: "This page shows the roles of each version, and the role bindings in force."
          )
        }
      />

      <.roles
        application={@application}
        streams={@streams}
        counts={@version_counts}
        bindings?={@bindings?}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case Deployments.application_overview(scope, application) do
      {:ok, overview} ->
        {held, socket} = Authorize.held(socket)

        {:ok,
         socket
         |> Tabs.assign_frame()
         |> Tabs.listen([{:application, application.id}])
         # The role bindings are a page of their own, linked for whoever it lets in for this
         # application, as the tabs link it.
         |> assign(:bindings?, Tabs.within?(held, EhosWeb.BindingsLive, application))
         |> versions(overview)}

      # #1208: the roles are for a holder of ehos.application.register.
      {:error, :forbidden} ->
        {:ok, Tabs.to_overview(socket)}
    end
  end

  @impl true
  # #688: a form's address is the tab's.
  def handle_params(%{"set" => set}, _uri, socket) when is_binary(set),
    do:
      {:noreply,
       push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}/access")}

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  # #1129: the tab says which deployment is in force and whether it carries the roles. A reader
  # whose right is gone meanwhile is told there is nothing to show. Every move reads it again, so an
  # environment the reader may see since, such as a new preview, shows too.
  def handle_info({Deployments, :moved, _deployment}, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case Deployments.application_overview(scope, application) do
      {:ok, overview} -> {:noreply, versions(socket, overview)}
      {:error, :forbidden} -> {:noreply, versions(socket, %{versions: [], environments: []})}
    end
  end

  defp versions(socket, overview) do
    socket
    |> assign(:version_counts, %{
      versions: length(overview.versions),
      environments: length(overview.environments)
    })
    |> stream(:versions, overview.versions, reset: true)
    |> stream(:environments, overview.environments, reset: true)
  end
end

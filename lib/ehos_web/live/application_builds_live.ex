defmodule EhosWeb.ApplicationBuildsLive do
  @moduledoc """
  The tab Builds of an application (D-146, D-230), at `/applications/:name/builds`, for whoever may
  read the application's builds: the builds its CI registered, newest first, filtered by a ref
  GitHub's token named (`?ref=`), each with what the token named, linked, and what the run stated,
  as text.

  For a holder of `ehos.application.deploy` in one of the application's ephemeral environments, a
  build offers "Deploy to an ephemeral environment", which opens the deploy page for that build
  (`EhosWeb.DeployLive`). A build that runs in one of the application's ephemeral environments
  offers "Remove <environment>" in its place, to whoever may remove it, which opens the typed
  removal under the builds. What each build offers is read again when a deployment of the
  application moves.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Builds
  import EhosWeb.ApplicationLive.Frame

  alias Ehos.Builds
  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Tabs
  alias EhosWeb.EnvironmentRemoval

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="builds"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
      />

      <.builds
        application={@application}
        builds={@builds}
        refs={@build_refs}
        ref={@build_ref}
        targets={@build_targets}
        running={@builds_running}
        removable={@build_removable}
        removing={@removing}
        removal_refused={@removal_refused}
        by_hand?={@by_hand?}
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
     |> assign(builds: [], build_refs: [], build_ref: nil, build_targets: :none)
     |> assign(:builds_running, %{})
     |> assign(build_removable: MapSet.new(), build_removable_of: nil)
     |> assign(removing: nil, removing_id: nil, removal_refused: nil)}
  end

  @impl true
  # #688: a form's address is not the Builds tab's.
  def handle_params(%{"set" => set}, _uri, socket) when is_binary(set),
    do: {:noreply, Tabs.to_overview(socket)}

  # D-146: the builds, read again each time they are shown, for whoever may read them; anyone else
  # goes to the Overview.
  def handle_params(params, _uri, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    ref = if params["ref"] in [nil, ""], do: nil, else: params["ref"]

    # The listing first: a reader it refuses is recorded, as the API records them.
    # The commits each build stated before it are its promotion's to show, not the list's.
    with {:ok, builds} <- Builds.list(scope, application.name, ref: ref, commits: false),
         {:ok, refs} <- Builds.refs(scope, application.name) do
      {:noreply,
       socket
       |> assign(:builds, builds)
       |> assign(build_refs: refs, build_ref: ref)
       |> assign(:build_targets, build_targets(socket))
       |> assign(:builds_running, builds_running(socket))
       |> build_removable()
       |> assign(removing: nil, removing_id: nil, removal_refused: nil)}
    else
      {:error, _not_theirs} -> {:noreply, Tabs.to_overview(socket)}
    end
  end

  # What the tab offers for each build, read again; a typed removal open for an environment no
  # longer offered closes.
  defp builds_again(socket) do
    # The environments are read again too: one removed meanwhile is offered no more.
    socket = Tabs.assign_environments(socket)

    socket =
      socket
      |> assign(:builds_running, builds_running(socket))
      |> assign(:build_removable_of, nil)
      |> build_removable()

    # The refusal under its field stays while the same removal stays open, of the environment the
    # tab showed: one made since under its name is not it (#1255).
    if still_offered?(socket),
      do: socket,
      else: EnvironmentRemoval.cancel(socket)
  end

  defp still_offered?(%{assigns: %{removing: name, removing_id: id}} = socket),
    do: name != nil and offered_id(socket, name) == id

  @impl true
  # #1221: which build runs where, and so whether a build offers Deploy or Remove.
  def handle_info({Deployments, :moved, _deployment}, socket),
    do: {:noreply, builds_again(socket)}

  @impl true
  def handle_event("filter_builds", params, socket) do
    query =
      case params["ref"] do
        ref when is_binary(ref) and ref != "" -> [ref: ref]
        _every -> []
      end

    {:noreply,
     push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}/builds?#{query}")}
  end

  # #1221: the typed removal of an environment a build runs in, opened under the builds, for one
  # the reader may remove, as EhosWeb.EnvironmentComponents draws it; the removal itself is
  # decided again, as on the Environments page.
  def handle_event("choose_removal", %{"name" => name}, socket) when is_binary(name),
    do: {:noreply, EnvironmentRemoval.choose(socket, name, offered_id(socket, name))}

  # A crafted event, with no name or one that is not text, opens nothing.
  def handle_event(action, _params, socket) when action in ["choose_removal", "cancel_removal"],
    do: {:noreply, EnvironmentRemoval.cancel(socket)}

  # Only one this tab offers; the tab opens again on the builds.
  def handle_event("remove_environment", params, socket) do
    %{current_scope: scope, application: application, build_removable: offered} = socket.assigns

    # The environment whose confirmation opened, while the tab still offers it; never one made
    # since under its name (#1255).
    shown = EnvironmentRemoval.shown(socket, params)

    removed =
      if shown != nil and offered_id(socket, params) == shown,
        do: EnvironmentRemoval.remove(scope, params, &(&1.name in offered), shown),
        else: {:refused, EhosWeb.EnvironmentsLive.refusal(:not_found)}

    case removed do
      {:removed, removed} ->
        {:noreply,
         socket
         |> put_flash(:info, EhosWeb.EnvironmentsLive.removed(removed))
         |> push_navigate(to: ~p"/applications/#{application.name}/builds")}

      {:confirm, name, said} ->
        {:noreply, assign(socket, :removal_refused, {name, said})}

      # Who may remove what is asked again, for a right lost or an environment gone meanwhile.
      {:refused, said} ->
        {:noreply, socket |> put_flash(:error, said) |> builds_again()}
    end
  end
end

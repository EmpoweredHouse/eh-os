defmodule EhosWeb.ApplicationLive.Builds do
  @moduledoc """
  Shows the tab Builds of an application (`EhosWeb.ApplicationBuildsLive`, D-146): the builds its
  CI registered, newest first, filtered by a ref; where each runs (D-156); and, for each, "Deploy
  to an ephemeral environment" or the removal of the ephemeral environments it runs in, with what
  the tab reads to offer them.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format
  import EhosWeb.EnvironmentComponents, only: [remove_button: 1, removal: 1]
  import EhosWeb.SourceComponents

  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.Environments

  attr :application, :map, required: true
  attr :builds, :list, required: true
  attr :refs, :list, required: true
  attr :ref, :string, default: nil
  attr :targets, :any, required: true, doc: "where a build may be deployed, or `:none`"
  attr :running, :map, required: true, doc: "the ephemeral environments each build runs in"
  attr :removable, :any, required: true, doc: "the names of those the reader may remove"
  attr :removing, :string, default: nil, doc: "the one whose typed removal is open"
  attr :removal_refused, :any, default: nil, doc: "why the name typed for it was refused"
  attr :by_hand?, :boolean, default: false, doc: "whether the reader may deploy an image by hand"

  @doc """
  The builds, the ref they are filtered by, and what the reader may do with each: deploy it, or
  remove an ephemeral environment it runs in, with the typed removal of the one chosen.
  """
  @spec builds(map()) :: Phoenix.LiveView.Rendered.t()
  # D-146: the builds its CI registered, the newest first, and the one ref they are filtered by.
  def builds(assigns) do
    ~H"""
    <.table_card id="builds" title="Builds" count={length(@builds)}>
      <:description>
        A build is an image of {@application.name} that its pipeline, or a person, registered with
        EHOS before anyone deploys it. This list shows the {Builds.list_limit()} newest builds, the newest first. If the pipeline
        registered the build, GitHub confirms its repository, ref, commit and run. The title, the
        author and the time of the commit come from the pipeline or the person, and EHOS does not
        check them. To try a build, deploy it to an ephemeral environment. The deployment is then a
        candidate, which a person may promote to production.
      </:description>
      <:actions :if={@refs != []}>
        <.form for={to_form(%{"ref" => @ref || ""})} id="builds-filter" phx-change="filter_builds">
          <.input
            type="select"
            name="ref"
            aria-label="Ref"
            value={@ref || ""}
            options={[{"All refs", ""} | Enum.map(@refs, &{visible(&1), &1})]}
          />
        </.form>
      </:actions>
      <:form :if={@removing}>
        <.removal
          id="removing"
          name={@removing}
          refused={EhosWeb.EnvironmentsLive.refused_name(@removal_refused, @removing)}
        />
      </:form>
      <:empty>
        <span id="no-builds">
          <%= cond do %>
            <% @ref && @refs != [] -> %>
              No builds from {visible(@ref)}. Select another ref, or All refs.
            <% @ref -> %>
              No builds from {visible(@ref)}.
            <% true -> %>
              No builds. A build shows here when the pipeline of {@application.name}, or a person, registers an image.
          <% end %>
        </span>
      </:empty>
      <:foot :if={@by_hand?}>
        <.link
          id="deploy-by-hand"
          navigate={~p"/applications/#{@application.name}/builds/deploy"}
          class="underline"
        >
          Deploy an image by hand
        </.link>
      </:foot>
      <.table id="builds-list" rows={@builds} row_id={&"build-#{&1.id}"} align="middle">
        <:col :let={build} label="Build">
          <.build id={"build-source-#{build.id}"} build={build} />
          <span class="block font-mono text-xs text-fg-tertiary">{short_image(build.image)}</span>
          <%!-- D-175: a utility service's description of its API, as it came, never rendered. --%>
          <a
            :if={build.openapi_path}
            id={"build-openapi-#{build.id}"}
            href={~p"/applications/#{@application.name}/builds/#{build.id}/openapi"}
            download
            class="block text-xs underline"
          >
            Download {build.openapi_path}
          </a>
        </:col>
        <%!-- D-156: where it runs, so a person sees what holds each ephemeral environment. --%>
        <:col :let={build} label="Runs in">
          <span id={"build-running-#{build.id}"} class="block">
            <.link
              :for={name <- Map.get(@running, build.id, [])}
              navigate={~p"/applications/#{@application.name}/environments/#{name}"}
              class="block font-mono underline"
            >
              {name}
            </.link>
          </span>
        </:col>
        <:col :let={build} label="Registered">
          <span class="eh-record whitespace-nowrap">{at(build.registered_at)}</span>
          <span :if={build.registered_by_person} class="block text-xs text-fg-secondary">
            by {build.registered_by_person.email}
          </span>
        </:col>
        <%!-- The decision is made on the deploy page, which asks where and previews it first. A
             build that runs in an ephemeral environment offers to remove it instead (#1221). --%>
        <:action :let={build} :if={@targets != :none or MapSet.size(@removable) > 0}>
          <%= case Enum.filter(Map.get(@running, build.id, []), &MapSet.member?(@removable, &1)) do %>
            <% [] -> %>
              <.link
                :if={@targets != :none}
                id={"deploy-build-#{build.id}"}
                navigate={~p"/applications/#{@application.name}/builds/deploy?#{[build: build.id]}"}
                class="btn btn-secondary whitespace-nowrap"
              >
                Deploy to an ephemeral environment
              </.link>
            <% running -> %>
              <div class="flex flex-col items-end gap-2">
                <.remove_button
                  :for={name <- running}
                  id={"remove-build-#{build.id}-#{name}"}
                  name={name}
                  label={"Remove #{name}"}
                />
              </div>
          <% end %>
        </:action>
      </.table>
    </.table_card>
    """
  end

  attr :application, :map, required: true
  attr :builds, :list, required: true, doc: "the builds, newest first"
  attr :running, :map, required: true, doc: "the ephemeral environments each build runs in"

  @doc """
  The 5 newest builds, on the overview of an application, each with where it runs, and a link to
  the tab Builds with all of them.
  """
  @spec latest_builds(map()) :: Phoenix.LiveView.Rendered.t()
  def latest_builds(assigns) do
    ~H"""
    <.table_card id="latest-builds" title="Latest builds" count={length(@builds)}>
      <:description>
        The newest images of {@application.name} that its pipeline, or a person, registered.
      </:description>
      <:empty>
        No builds. A build shows here when the pipeline of {@application.name}, or a person, registers an image.
      </:empty>
      <.table id="latest-builds-list" rows={Enum.take(@builds, 5)} row_id={&"latest-build-#{&1.id}"}>
        <:col :let={build} label="Build">
          <.build id={"latest-build-source-#{build.id}"} build={build} />
          <span class="block font-mono text-xs text-fg-tertiary">{short_image(build.image)}</span>
        </:col>
        <:col :let={build} label="Runs in">
          <.link
            :for={name <- Map.get(@running, build.id, [])}
            navigate={~p"/applications/#{@application.name}/environments/#{name}"}
            class="block font-mono underline"
          >
            {name}
          </.link>
        </:col>
        <:col :let={build} label="Registered">
          <span class="eh-record whitespace-nowrap">{at(build.registered_at)}</span>
        </:col>
      </.table>
      <:foot :if={length(@builds) > 5}>
        <.link
          id="latest-builds-all"
          navigate={~p"/applications/#{@application.name}/builds"}
          class="underline"
        >
          Show all builds
        </.link>
      </:foot>
    </.table_card>
    """
  end

  @doc """
  Where the reader may deploy a build of the page's application: its ephemeral environments among
  the page's tabs where they may deploy, or `[]` when they may make a new one; `:none` offers
  nothing.
  """
  @spec build_targets(Phoenix.LiveView.Socket.t()) :: [map()] | :none
  # Whether to offer deploying a build, which the deploy page decides: to one of the application's
  # own ephemeral environments where the person may deploy it, or to a new one they may make
  # (D-156); production is reached by promotion (D-105). `:none` offers nothing.
  def build_targets(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    targets =
      Enum.filter(tabs, fn environment ->
        environment.type == :ephemeral and environment.application_id == application.id and
          Authority.allowed?(
            scope.person,
            "ehos.application.deploy",
            {:application, application.id, environment.id}
          )
      end)

    if targets == [] and not Environments.makes_ephemeral?(scope, application),
      do: :none,
      else: targets
  end

  @doc """
  Assigns `build_removable`, the names of the application's ephemeral environments the reader may
  remove, and `build_removable_of`, the ids of the page's tabs it was read for; unless the tabs are
  those it was last read for.
  """
  @spec build_removable(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  # #1221: the names of the application's ephemeral environments the reader may remove, as the
  # Environments page offers them.
  # #1222: who may remove which is asked again when the tabs change, or a removal fails, not each
  # time the Builds tab opens or its filter changes; the removal itself is decided again anyway.
  def build_removable(%{assigns: %{tabs: tabs, build_removable_of: of}} = socket) do
    ids = Enum.map(tabs, & &1.id)

    if ids == of,
      do: socket,
      else: assign(socket, build_removable: removable_names(socket), build_removable_of: ids)
  end

  @doc """
  The id of the tab of that name, or of the event's `"name"`, that the Builds tab offers Remove
  for, or `nil`.
  """
  @spec offered_id(Phoenix.LiveView.Socket.t(), String.t() | map() | nil) :: String.t() | nil
  def offered_id(socket, %{"name" => name}) when is_binary(name), do: offered_id(socket, name)

  def offered_id(%{assigns: %{tabs: tabs, build_removable: offered}}, name)
      when is_binary(name) do
    if name in offered, do: Enum.find_value(tabs, &(&1.name == name && &1.id))
  end

  def offered_id(_socket, _params), do: nil

  defp removable_names(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    ephemeral = Enum.filter(tabs, &(&1.application_id == application.id))
    ids = EhosWeb.EnvironmentsLive.removable(scope, ephemeral)
    for environment <- ephemeral, environment.id in ids, into: MapSet.new(), do: environment.name
  end

  @doc """
  The application's ephemeral environments among the page's tabs, by the build that runs in each,
  as a map of a build's id to their names; from `in_force`, the deployments in force by
  environment as `Ehos.Deployments.in_force_by_environment/1` gives them, when the caller read
  them already.
  """
  @spec builds_running(Phoenix.LiveView.Socket.t(), %{Ecto.UUID.t() => map()} | nil) :: %{
          String.t() => [String.t()]
        }
  # D-156: the application's own ephemeral environments the page shows, by the build of the newest
  # deployment there that may be in force.
  def builds_running(socket, in_force \\ nil)

  def builds_running(%{assigns: %{application: application}} = socket, nil),
    do: builds_running(socket, Deployments.in_force_by_environment(application.id))

  def builds_running(%{assigns: %{application: application, tabs: tabs}}, in_force) do
    for environment <- tabs,
        environment.type == :ephemeral and environment.application_id == application.id,
        %{build_id: build_id} when is_binary(build_id) <- [in_force[environment.id]],
        reduce: %{} do
      running -> Map.update(running, build_id, [environment.name], &(&1 ++ [environment.name]))
    end
  end
end

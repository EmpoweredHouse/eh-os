defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  One application: its manifest versions, the version in force in each environment, and the
  activation of a version in an environment (D-32).

  Activating shows first what it changes against the version in force there. A role that grows
  gives everyone bound to it more than they had, and the page says so before anything is changed.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.application.register", scope: :application

  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Environments

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {@application.name}
        <:subtitle>Its manifest versions, and which one is in force in each environment.</:subtitle>
      </.header>

      <.table id="environments" rows={@environments} row_id={&"environment-#{&1.id}"}>
        <:col :let={environment} label="Environment">{environment.name} ({environment.type})</:col>
        <:col :let={environment} label="In force">
          {digest_or_none(@in_force[environment.id])}
        </:col>
        <:col :let={environment} label="Activate">
          <.form
            for={@activation_form}
            id={"review-#{environment.id}"}
            phx-submit="review"
          >
            <input type="hidden" name="environment_id" value={environment.id} />
            <select name="version_id" class="select select-sm" aria-label="Version">
              <option :for={version <- @versions} value={version.id}>{short(version)}</option>
            </select>
            <.button id={"review-button-#{environment.id}"}>Review</.button>
          </.form>
        </:col>
      </.table>

      <p :if={@environments == []} id="no-environments" class="text-sm">
        There are no environments yet. Create one with Ehos.Release.create_environment/2.
      </p>

      <section :if={@pending} id="activation-review" class="space-y-2">
        <h2 class="text-lg font-semibold">
          Activate {short(@pending.version)} in {@pending.environment.name}
        </h2>

        <p :if={@pending.diff.roles_grown != []} id="roles-grown" class="alert alert-warning">
          Everyone bound to these roles in {@pending.environment.name} gains capabilities:
          <span :for={{role, added} <- @pending.diff.roles_grown} class="block">
            {role} gains {Enum.join(added, ", ")}
          </span>
        </p>

        <.list>
          <:item title="Capabilities added">{none_or(@pending.diff.capabilities_added)}</:item>
          <:item title="Capabilities removed">{none_or(@pending.diff.capabilities_removed)}</:item>
          <:item title="Roles added">{none_or(@pending.diff.roles_added)}</:item>
          <:item title="Roles removed">{none_or(@pending.diff.roles_removed)}</:item>
          <:item title="Roles that shrink">
            {none_or(
              Enum.map(@pending.diff.roles_shrunk, fn {role, removed} ->
                "#{role} loses #{Enum.join(removed, ", ")}"
              end)
            )}
          </:item>
        </.list>

        <.button variant="primary" id="confirm-activation" phx-click="activate">Activate</.button>
        <.button id="cancel-activation" phx-click="cancel">Cancel</.button>
      </section>

      <.table id="versions" rows={@versions} row_id={&"version-#{&1.id}"}>
        <:col :let={version} label="Version">
          <span class="font-mono text-xs break-all">{version.digest}</span>
        </:col>
        <:col :let={version} label="Submitted">{version.inserted_at}</:col>
        <:col :let={version} label="Roles">{roles(version)}</:col>
      </.table>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:activation_form, to_form(%{}))
     |> assign(:pending, nil)
     |> load()}
  end

  defp load(socket) do
    application = socket.assigns.application
    environments = Environments.list_environments()

    in_force =
      Map.new(environments, &{&1.id, Applications.version_in_force(application, &1)})

    socket
    |> assign(:versions, Applications.list_versions(application))
    |> assign(:environments, environments)
    |> assign(:in_force, in_force)
  end

  @impl true
  def handle_event(
        "review",
        %{"version_id" => version_id, "environment_id" => environment_id},
        socket
      ) do
    application = socket.assigns.application

    with %ManifestVersion{} = version <- Applications.get_version(application, version_id),
         %Environments.Environment{} = environment <-
           Environments.get_environment(environment_id) do
      from = socket.assigns.in_force[environment.id]

      diff =
        Applications.diff(
          from && ManifestVersion.document(from),
          ManifestVersion.document(version)
        )

      {:noreply,
       assign(socket, :pending, %{version: version, environment: environment, diff: diff})}
    else
      nil -> {:noreply, put_flash(socket, :error, "That version or environment does not exist.")}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :pending, nil)}

  def handle_event("activate", _params, %{assigns: %{pending: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("activate", _params, socket) do
    %{version: version, environment: environment} = socket.assigns.pending

    case Applications.activate(socket.assigns.current_scope, version, environment) do
      {:ok, _in_force} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{short(version)} is in force in #{environment.name}.")
         |> assign(:pending, nil)
         |> load()}

      {:error, :forbidden} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           "Activating in #{environment.name} needs ehos.application.register there."
         )
         |> assign(:pending, nil)}
    end
  end

  defp short(%ManifestVersion{digest: "sha256:" <> hex}),
    do: "sha256:" <> String.slice(hex, 0, 12)

  defp digest_or_none(nil), do: "none"
  defp digest_or_none(version), do: short(version)

  defp none_or([]), do: "none"
  defp none_or(names), do: Enum.join(names, ", ")

  defp roles(version) do
    version
    |> ManifestVersion.document()
    |> Map.fetch!("roles")
    |> Enum.map_join(", ", & &1["name"])
  end
end

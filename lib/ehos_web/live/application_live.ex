defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  One application: its manifest versions, the version in force in each environment, and the
  activation of a version in an environment (D-32).

  Activating shows first what it changes against the version in force there now. A role that
  grows gives everyone bound to it more than they had, and the page says so before anything is
  changed. A version whose authority digest is the one in force, such as one that changes only a
  port, changes no one's authority, and the page says that instead (D-52). If another activation
  lands in between, the activation is refused and the page asks for a new review, so what is
  activated is what was shown.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.application.register", scope: :within_application

  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        {@application.name}
        <:subtitle>Its manifest versions, and which one is in force in each environment.</:subtitle>
      </.header>

      <.table id="environments" rows={@streams.environments}>
        <:col :let={{_id, row}} label="Environment">
          {row.environment.name} ({row.environment.type})
        </:col>
        <:col :let={{_id, row}} label="In force">{digest_or_none(row.in_force)}</:col>
        <:col :let={{_id, row}} label="Activate">
          <.form for={@activation_form} id={"review-#{row.id}"} phx-submit="review">
            <input type="hidden" name="environment_id" value={row.id} />
            <select name="version_id" class="select select-sm" aria-label="Version">
              <option :for={{label, id} <- @version_options} value={id}>{label}</option>
            </select>
            <.button id={"review-button-#{row.id}"}>Review</.button>
          </.form>
        </:col>
      </.table>

      <p :if={not @environments?} id="no-environments" class="text-sm">
        There are no environments yet. Create one with Ehos.Release.create_environment/2.
      </p>

      <section :if={@pending} id="activation-review" class="space-y-2">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
          Activate {short(@pending.version)} in {@pending.environment.name}
        </h2>

        <.notice :if={@pending.authority == "unchanged"} id="authority-unchanged">
          This version grants what the version in force grants, so activating it changes no
          one's authority in {@pending.environment.name}.
        </.notice>

        <p
          :if={@pending.diff.roles_grown != []}
          id="roles-grown"
          class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
        >
          Everyone bound to these roles in {@pending.environment.name} gains capabilities:
          <span :for={{role, added} <- @pending.diff.roles_grown} class="block">
            {role} gains {Enum.join(added, ", ")}
          </span>
        </p>

        <.list>
          <:item title="In force now">{digest_or_none(@pending.in_force)}</:item>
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

      <.table id="versions" rows={@streams.versions}>
        <:col :let={{_id, row}} label="Version">
          <span class="font-mono text-xs break-all">{row.version.digest}</span>
        </:col>
        <:col :let={{_id, row}} label="Submitted">{row.version.inserted_at}</:col>
        <:col :let={{_id, row}} label="Roles">
          <span :for={{role, capabilities} <- row.roles} class="block">
            <span class="font-medium text-fg">{role}</span>: {Enum.join(capabilities, ", ")}
          </span>
        </:col>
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

  # EhosWeb.Authorize has let only a holder of ehos.application.register within this application
  # this far, which is what the overview asks for. It lists only the environments they hold it in.
  defp load(socket) do
    {:ok, overview} =
      Applications.overview(socket.assigns.current_scope, socket.assigns.application)

    socket
    |> assign(:version_options, Enum.map(overview.versions, &{short(&1.version), &1.id}))
    |> assign(:environments?, overview.environments != [])
    |> stream(:versions, overview.versions, reset: true)
    |> stream(:environments, overview.environments, reset: true)
  end

  @impl true
  # An event can carry anything, or nothing, for either id: the review authorizes it first all the
  # same, and records a refusal.
  def handle_event("review", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    params = if is_map(params), do: params, else: %{}

    case Applications.review(scope, application, params["version_id"], params["environment_id"]) do
      {:ok, pending} -> {:noreply, assign(socket, :pending, pending)}
      {:error, :not_found} -> {:noreply, not_found(socket)}
      {:error, :forbidden} -> {:noreply, forbidden(socket, "review")}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :pending, nil)}

  def handle_event("activate", _params, %{assigns: %{pending: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("activate", _params, socket) do
    %{version: version, environment: environment, in_force: in_force} = socket.assigns.pending
    replacing = in_force && in_force.id

    case Applications.activate(socket.assigns.current_scope, version, environment,
           replacing: replacing
         ) do
      {:ok, _in_force} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{short(version)} is in force in #{environment.name}.")
         |> assign(:pending, nil)
         |> load()}

      {:error, :changed} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           "The version in force in #{environment.name} changed after the review. Review again."
         )
         |> assign(:pending, nil)
         |> load()}

      {:error, :forbidden} ->
        {:noreply, forbidden(socket, "activate in #{environment.name}")}

      # D-58: the environment was removed after the review.
      {:error, :not_found} ->
        {:noreply, socket |> not_found() |> load()}
    end
  end

  defp not_found(socket) do
    socket
    |> put_flash(:error, "That version or environment does not exist.")
    |> assign(:pending, nil)
  end

  defp forbidden(socket, action) do
    socket
    |> put_flash(:error, "To #{action} needs ehos.application.register there.")
    |> assign(:pending, nil)
  end

  defp short(%ManifestVersion{digest: "sha256:" <> hex}),
    do: "sha256:" <> String.slice(hex, 0, 12)

  defp digest_or_none(nil), do: "none"
  defp digest_or_none(version), do: short(version)

  defp none_or([]), do: "none"
  defp none_or(names), do: Enum.join(names, ", ")
end

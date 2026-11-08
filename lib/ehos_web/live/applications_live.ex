defmodule EhosWeb.ApplicationsLive do
  @moduledoc """
  The applications EHOS governs, and, at `?new` in the list's place, the upload of an application
  manifest (D-32). An upload
  creates the application when it is new, or adds a version; the same document twice changes
  nothing. The page offers it to register a new application (#1212): after that, an application's
  versions come with its builds (D-146, D-154), which a person deploys from its Builds tab (D-156).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.application.register"

  alias Ehos.Applications

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header :if={not @uploading?}>
        Applications
        <:subtitle>
          The applications that EHOS governs. To register a new application, upload its first
          application manifest. Do this one time, before you trust the repository of the
          application. The manifest names the roles of the application, and what it offers and
          needs. After that, each build of the application brings its manifest. To deploy a build,
          use the Builds tab on the page of the application.
          <.docs_link path="manifest.md">The application manifest</.docs_link>
        </:subtitle>
        <:actions>
          <.button variant="primary" id="new-manifest" patch={~p"/applications?new"}>
            Register an application
          </.button>
        </:actions>
      </.header>

      <.header :if={@uploading?}>
        Register an application
        <:subtitle>
          Upload the first application manifest of a new application. EHOS registers the
          application. Then trust its repository on its Trusted repositories page, so that its
          pipeline can register builds. If EHOS has the application, a new manifest adds a version
          of its roles, and EHOS deploys nothing.
          <.docs_link path="manifest.md">The application manifest</.docs_link>
          <.link id="back-to-applications" patch={~p"/applications"} class="underline">
            Back to the applications
          </.link>
        </:subtitle>
      </.header>

      <.table :if={not @uploading?} id="applications" rows={@streams.applications}>
        <:col :let={{_id, application}} label="Name">
          <.link navigate={~p"/applications/#{application.name}"}>{application.name}</.link>
        </:col>
        <:empty>
          No applications. An application shows here when a person registers it with its first
          application manifest.
        </:empty>
      </.table>

      <.form
        :if={@uploading?}
        for={@upload_form}
        id="manifest-upload"
        phx-change="validate"
        phx-submit="upload"
        class="space-y-3"
      >
        <div class="fieldset">
          <label for={@uploads.manifest.ref} class="label mb-1">Application manifest (JSON)</label>
          <.live_file_input upload={@uploads.manifest} class="file-input w-full" />
        </div>
        <%= for entry <- @uploads.manifest.entries, error <- upload_errors(@uploads.manifest, entry) do %>
          <p class="text-error text-sm">{upload_error(error)}</p>
        <% end %>
        <.button variant="primary" phx-disable-with="Uploading..." id="upload-manifest">
          Upload manifest
        </.button>
      </.form>

      <ul
        :if={@uploading? and @refusals != []}
        id="manifest-refusals"
        class="text-error text-sm list-disc pl-6"
      >
        <li :for={refusal <- @refusals}>{refusal}</li>
      </ul>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only a holder of ehos.application.register this far.
    {:ok,
     socket
     |> assign(:refusals, [])
     |> assign(:upload_form, to_form(%{}))
     |> assign(:uploading?, false)
     # Defined empty, so the list's place is there when the form is opened first.
     |> stream(:applications, [])
     |> allow_upload(:manifest,
       accept: ~w(.json),
       max_entries: 1,
       max_file_size: Applications.max_manifest_bytes()
     )}
  end

  # `?new` opens the upload in place of the list. The list is read whenever it is shown: what was
  # streamed to it while the form stood in its place is gone.
  @impl true
  def handle_params(params, _uri, socket) do
    uploading? = Map.has_key?(params, "new")
    title = if uploading?, do: "Register an application", else: "Applications"
    socket = assign(socket, uploading?: uploading?, page_title: title, refusals: [])

    if uploading? do
      {:noreply, socket}
    else
      {:ok, applications} = Applications.list_applications(socket.assigns.current_scope)
      {:noreply, socket |> forget_files() |> stream(:applications, applications, reset: true)}
    end
  end

  # A file chosen on a form that was left is not kept for the next one: an entry still in progress
  # would refuse the next upload's consumption.
  defp forget_files(socket) do
    Enum.reduce(socket.assigns.uploads.manifest.entries, socket, fn entry, socket ->
      cancel_upload(socket, :manifest, entry.ref)
    end)
  end

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, socket}

  # `path` is the temporary file LiveView wrote the upload to, never a path from the client, so
  # Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("upload", _params, socket) do
    # D-39: a browser holds a submit back while a file waits; a crafted one is asked for a file.
    documents =
      case uploaded_entries(socket, :manifest) do
        {_completed, [_waiting | _]} ->
          []

        {_completed, []} ->
          consume_uploaded_entries(socket, :manifest, fn %{path: path}, _entry ->
            {:ok, File.read!(path)}
          end)
      end

    case documents do
      [] -> {:noreply, assign(socket, :refusals, ["Choose a manifest to upload."])}
      [document] -> submit(socket, document)
    end
  end

  defp submit(socket, document) do
    case Applications.submit_manifest(socket.assigns.current_scope, document) do
      {:ok, %{application: application} = version, outcome} ->
        {:noreply,
         socket
         |> put_flash(:info, submitted(outcome, application, version))
         # The version it recorded is on the Roles tab, not the Builds tab the page opens on.
         |> push_navigate(to: ~p"/applications/#{application.name}?#{[tab: "roles"]}")}

      {:error, :forbidden} ->
        {:noreply, assign(socket, :refusals, [refusal(:forbidden)])}

      {:error, refusals} ->
        {:noreply, assign(socket, :refusals, refusals)}
    end
  end

  defp submitted(:created, application, version),
    do: "EHOS recorded the version #{version.digest} of #{application.name}."

  defp submitted(:known, application, version),
    do:
      "#{application.name} already has the version #{version.digest}. " <>
        "EHOS changed nothing."

  @doc """
  The sentence for a refused submission: the page's, and EHOS's API's for the same reason
  (`docs/refusals.md`).
  """
  @spec refusal(:forbidden) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot register this application. " <>
        "Ask a person who manages role bindings for a role that grants " <>
        "ehos.application.register."

  defp upload_error(:too_large), do: "The manifest is larger than 1 MiB."
  defp upload_error(:not_accepted), do: "A manifest is a .json file."
  defp upload_error(:too_many_files), do: "Upload one manifest at a time."
end

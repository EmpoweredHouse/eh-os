defmodule EhosWeb.ApplicationsLive do
  @moduledoc """
  Lists the applications EHOS governs, each with its kind, what runs in its production
  environments, its open previews and its last deployment (`Ehos.Deployments.facts/2`), as a table
  card with a search past 8 rows, and, at `?new` under the head of the card, uploads an application manifest (D-32), or the
  `ehos.yaml` of a utility service, from which EHOS writes its manifest (D-175). The upload links
  to the check of an `ehos.yaml` (D-223). An upload creates the application when it is new, or adds a
  version; the same document twice changes nothing. The page offers it to register a new application: after that,
  an application's versions come with its builds (D-146), which a person deploys from its Builds
  tab.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.application.register"

  alias Ehos.Applications
  alias Ehos.Deployments
  alias EhosWeb.ApplicationFacts
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.DocumentChecks
  alias EhosWeb.Duration

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header title="Applications" />

      <.table_card
        id="applications"
        title="Applications"
        count={@count}
        search="search"
        query={@query}
      >
        <:description>
          The applications and utility services that EHOS governs.
          <.docs_link path="manifest.md">The application manifest</.docs_link>
        </:description>
        <:actions>
          <.button variant="primary" id="new-manifest" patch={~p"/applications?new"}>
            Register an application
          </.button>
        </:actions>
        <:form :if={@uploading?}>
          <.form
            for={@upload_form}
            id="manifest-upload"
            phx-change="validate"
            phx-submit="upload"
            class="space-y-3"
          >
            <p id="manifest-help" class="text-sm text-fg-secondary">
              To register a new application, upload its first application manifest. Do this one
              time, before you trust the repository of the application. The manifest names the
              roles of the application, and what it offers and needs. A utility service has no
              contract and no roles: upload its ehos.yaml, which says kind: service. EHOS writes the
              manifest from it. Then trust the repository on its Trusted repositories page, so that
              its pipeline can register builds. If EHOS has the application, a new manifest adds a
              version, and EHOS deploys nothing. After that, each build of the application brings its manifest. To
              deploy a build, use the Promotions tab on the page of the application.
            </p>
            <div class="fieldset">
              <label for={@uploads.manifest.ref} class="label mb-1">
                Application manifest (JSON), or ehos.yaml of a utility service
              </label>
              <.live_file_input upload={@uploads.manifest} class="file-input w-full" />
              <.link
                id="open-ehos-yaml-check"
                navigate={~p"/ehos-yaml"}
                class="mt-1 text-sm underline"
              >
                Check an ehos.yaml first
              </.link>
            </div>
            <%= for entry <- @uploads.manifest.entries, error <- upload_errors(@uploads.manifest, entry) do %>
              <p class="text-error text-sm">{upload_error(error)}</p>
            <% end %>
            <ul
              :if={@refusals != []}
              id="manifest-refusals"
              class="text-error text-sm list-disc pl-6"
            >
              <li :for={refusal <- @refusals}>{refusal}</li>
            </ul>
            <div class="flex flex-wrap gap-2">
              <.button variant="primary" phx-disable-with="Uploading..." id="upload-manifest">
                Upload manifest
              </.button>
              <.button id="cancel-manifest" patch={~p"/applications"}>Cancel</.button>
            </div>
          </.form>
        </:form>
        <:empty>
          <%= if @query == "" do %>
            No applications. An application shows here when a person registers it with its first
            application manifest.
          <% else %>
            No application has a name that holds "{@query}".
          <% end %>
        </:empty>
        <.table
          id="applications-table"
          rows={@streams.applications}
          row_link={fn {_id, application} -> {:navigate, ~p"/applications/#{application.name}"} end}
          row_label={fn {_id, application} -> application.name end}
        >
          <:col :let={{_id, application}} label="Name">
            <span class="whitespace-nowrap">{application.name}</span>
          </:col>
          <:col :let={{_id, application}} label="Kind">{Format.kind(application.kind)}</:col>
          <:col :let={{_id, application}} label="Production environments">
            <ApplicationFacts.production application={application.name} facts={application.facts} />
          </:col>
          <:col :let={{_id, application}} label="Previews">
            <ApplicationFacts.previews facts={application.facts} />
          </:col>
          <:col :let={{_id, application}} label="Last deployed">
            <ApplicationFacts.last_deployed facts={application.facts} />
          </:col>
        </.table>
      </.table_card>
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
     |> assign(query: "", count: 0)
     |> stream(:applications, [])
     # Browsers name YAML's type in different ways, and MIME knows no `.yaml`, so any file is
     # taken, as the checking page takes one: EHOS reads what it holds, never its name or type.
     |> allow_upload(:manifest,
       accept: :any,
       max_entries: 1,
       max_file_size: Applications.max_manifest_bytes()
     )}
  end

  # `?new` opens the upload under the head of the card, above the list, which stays.
  @impl true
  def handle_params(params, _uri, socket) do
    uploading? = Map.has_key?(params, "new")
    title = if uploading?, do: "Register an application", else: "Applications"
    socket = assign(socket, uploading?: uploading?, page_title: title, refusals: [])
    socket = if uploading?, do: socket, else: forget_files(socket)

    {:noreply, listed(socket, socket.assigns.query)}
  end

  # The applications whose name holds `query`, any case; all of them for an empty one.
  defp listed(socket, query) do
    scope = socket.assigns.current_scope
    {:ok, applications} = Applications.list_applications(scope)
    needle = query |> String.trim() |> String.downcase()
    shown = Enum.filter(applications, &String.contains?(String.downcase(&1.name), needle))
    # #2366: what runs in production, the open previews and the last deployment, one read each.
    facts = Deployments.facts(scope, Enum.map(shown, & &1.id))

    shown =
      Enum.map(
        shown,
        &%{id: &1.id, name: &1.name, kind: &1.kind, facts: Map.fetch!(facts, &1.id)}
      )

    socket
    |> assign(query: query, count: length(shown))
    |> stream(:applications, shown, reset: true)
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

  # D-39: only text narrows the list; anything else shows it whole.
  def handle_event("search", %{"query" => query}, socket) when is_binary(query),
    do: {:noreply, listed(socket, query)}

  def handle_event("search", _params, socket), do: {:noreply, listed(socket, "")}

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
      [] ->
        {:noreply, assign(socket, :refusals, ["Choose a manifest or an ehos.yaml to upload."])}

      [document] ->
        submit(socket, document)
    end
  end

  defp submit(socket, document) do
    case counted_submission(socket.assigns.current_scope, document) do
      {:ok, %{application: application} = version, outcome} ->
        {:noreply,
         socket
         |> put_flash(:info, submitted(outcome, application, version))
         # The version it recorded is on the Access tab, not on the tab the page opens on.
         |> push_navigate(to: ~p"/applications/#{application.name}/access")}

      {:error, :forbidden} ->
        {:noreply, assign(socket, :refusals, [refusal(:forbidden)])}

      {:error, retry_after_ms} when is_integer(retry_after_ms) ->
        # The upload was consumed, so the page has no file to send again.
        wait = Duration.seconds(div(retry_after_ms, 1000) + 1)

        {:noreply,
         assign(socket, :refusals, [
           "EHOS did not read the file. You sent too many files. Choose the file again in #{wait}."
         ])}

      {:error, refusals} ->
        {:noreply, assign(socket, :refusals, refusals)}
    end
  end

  # #1388: counted with the person's checks, before the document is read.
  defp counted_submission(scope, document) do
    with :ok <- DocumentChecks.hit(scope.person.id),
         do: Applications.submit_file(scope, document)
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

  defp upload_error(:too_large), do: "The file is larger than 1 MiB."

  defp upload_error(:too_many_files), do: "Upload one file at a time."
end

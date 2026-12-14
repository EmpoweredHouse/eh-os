defmodule EhosWeb.ApplicationLive.ServiceEntries do
  @moduledoc """
  The service entries of environment templates on the tab Previews of an application
  (`EhosWeb.ApplicationPreviewsLive`, D-188, D-190). On a utility service's page, the entries that
  name the service, for a person who may deploy it, with "Add service entry" and "Remove service
  entry". On any other application's page, the entries that copy services into its previews,
  read-only, for a person who may deploy it or approve its releases. The application's side agrees
  to an entry's hosts on the page of promotions waiting for that person
  (`EhosWeb.WaitingPromotionsLive`). Each change is decided by `Ehos.TemplateEntries`, and refused
  there as EHOS's API refuses it.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format, only: [at: 1]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.TemplateEntries
  alias EhosWeb.ApplicationLive.ServiceAgreements, as: ServiceAgreementsView
  alias EhosWeb.TemplateServiceEntryController

  attr :application, :map, required: true
  attr :entries, :any, required: true, doc: "see `assign_service_entries/1`"
  attr :templates, :list, default: []
  attr :sources, :list, default: []
  attr :form, :any, default: nil
  attr :template, :string, default: nil, doc: "on an application's page, the template shown"

  @doc "The service entries the application's page shows its reader (`assign_service_entries/1`)."
  @spec service_entries(map()) :: Phoenix.LiveView.Rendered.t()
  def service_entries(%{application: %{kind: :service}} = assigns) do
    ~H"""
    <.table_card
      id="service-entries"
      title="Copies in pull request previews of other applications"
      count={length(@entries)}
    >
      <:description>
        A service entry on an environment template copies {@application.name} into each ephemeral environment of one application made from that template. The copy is the version of {@application.name} that is active in the production environment of the entry. EHOS makes it when that application is deployed there and asks for {@application.name}. A person who can deploy {@application.name} adds and removes an entry. If {@application.name} sends data to hosts outside the installation, a person who can approve the releases of the application must also agree to those hosts.
      </:description>
      <:actions :if={@templates != [] and @sources != []}>
        <.button
          id="new-service-entry"
          class="btn btn-secondary btn-sm"
          phx-click={JS.toggle_class("hidden", to: "#service-entry-form")}
          aria-controls="service-entry-form"
        >
          Add a service entry
        </.button>
      </:actions>
      <:notice :if={@templates == [] or @sources == []}>
        <p :if={@templates == []} id="no-entry-templates" class="text-sm text-fg-tertiary">
          This installation has no environment template. A person who manages environments makes one on the Environment templates page.
        </p>
        <p
          :if={@templates != [] and @sources == []}
          id="no-entry-sources"
          class="text-sm text-fg-tertiary"
        >
          This installation has no production environment. An entry copies {@application.name} from one.
        </p>
      </:notice>
      <:form :if={@templates != [] and @sources != []}>
        <.form
          for={@form}
          id="service-entry-form"
          phx-submit="set_service_entry"
          class={["form-row", !given?(@form) && "hidden"]}
        >
          <.input
            field={@form[:template]}
            type="select"
            label="Environment template"
            options={@templates}
            required
          />
          <.input
            field={@form[:application]}
            type="text"
            label="Application"
            placeholder="office"
            required
          />
          <.input
            field={@form[:source]}
            type="select"
            label="Copied from"
            options={@sources}
            required
          />
          <.button id="add-service-entry" type="submit">Add service entry</.button>
        </.form>
      </:form>
      <:empty>
        No service entries name {@application.name}. An entry shows here when a person who can deploy {@application.name} adds one.
      </:empty>

      <.table
        id="service-entries-list"
        rows={@entries}
        row_id={&"service-entry-#{&1.listed.entry.id}"}
        align="middle"
      >
        <:col :let={placed} label="Environment template">
          <span class="font-mono">{placed.template.name}</span>
        </:col>
        <:col :let={placed} label="Application">
          <span class="font-mono">{placed.application}</span>
        </:col>
        <:col :let={placed} label="Copied from">
          <span class="font-mono">{placed.listed.source}</span>
        </:col>
        <:col :let={placed} label="Hosts outside">
          <ServiceAgreementsView.hosts hosts={placed.listed.hosts} />
        </:col>
        <:col :let={placed} label="Application's side"><.side listed={placed.listed} /></:col>
        <:col :let={placed} label="Set">{set_said(placed.listed)}</:col>
        <:col :let={placed} label="">
          <.button
            id={"remove-service-entry-#{placed.listed.entry.id}"}
            variant="danger"
            phx-click="remove_service_entry"
            phx-value-entry={placed.listed.entry.id}
            data-confirm={"Remove the service entry #{@application.name} for #{placed.application} from the environment template #{placed.template.name}? The next deployment of #{placed.application} in an ephemeral environment made from it withdraws the copy there."}
          >
            Remove service entry
          </.button>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # #2386: on an application's page, the utility services copied into the previews made from the
  # environment template the tab shows.
  def service_entries(assigns) do
    assigns =
      assign(
        assigns,
        :rows,
        Enum.filter(assigns.entries, &(&1.template.name == assigns.template))
      )

    ~H"""
    <.table_card id="service-entries" title="Utility services" count={length(@rows)}>
      <:description>
        A preview also runs the production version of these services, when {@application.name} asks for them.
      </:description>
      <:empty>
        No utility services. A service shows here when a person who can deploy it adds it, on the page of the service.
      </:empty>
      <:foot :if={@rows != []}>
        <span class="text-fg-tertiary">
          A person who can deploy a service adds or removes it on the page of the service.
        </span>
      </:foot>
      <.table id="service-entries-list" rows={@rows} row_id={&"service-entry-#{&1.listed.entry.id}"}>
        <:col :let={row} label="Service"><span class="font-mono">{row.listed.service}</span></:col>
        <:col :let={row} label="Copied from"><span class="font-mono">{row.listed.source}</span></:col>
        <:col :let={row} label="Sends data to">
          <ServiceAgreementsView.hosts hosts={row.listed.hosts} />
        </:col>
        <:col :let={row} label="State">
          <.side listed={row.listed} />
          <span class="mt-1 block text-xs text-fg-tertiary">Set {set_said(row.listed)}</span>
        </:col>
      </.table>
    </.table_card>
    """
  end

  attr :listed, :map, required: true

  @doc "The application's side of an entry: not needed, waiting, or agreed and by whom."
  @spec side(map()) :: Phoenix.LiveView.Rendered.t()
  def side(assigns) do
    ~H"""
    <%= case @listed.application_side do %>
      <% :not_needed -> %>
        <span class="text-fg-tertiary">not needed</span>
      <% :waiting -> %>
        <.badge kind={:neutral}>waits</.badge>
      <% :agreed -> %>
        <.badge kind={:accent}>agreed</.badge>
        <span :if={@listed.application_agreed_by} class="mt-1 block text-fg-tertiary">
          by {@listed.application_agreed_by}
        </span>
    <% end %>
    """
  end

  @doc "When an entry was set and by whom, as a cell says it."
  @spec set_said(map()) :: String.t()
  def set_said(listed),
    do: "#{at(listed.entry.set_at)}#{if listed.set_by, do: " by #{listed.set_by}"}"

  @doc """
  Assigns no service entries, and `service_entries?` as `nil`, not yet read: what the page holds
  at mount, where `EhosWeb.ObjectHooks` answered already whether the tab is the reader's.
  """
  @spec assign_service_entries_unread(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_service_entries_unread(socket) do
    socket
    |> assign(service_entries?: nil, service_entries: nil)
    |> assign(service_entry_templates: [], service_entry_sources: [])
    |> assign(:service_entry_form, empty_form())
  end

  @doc """
  Assigns `service_entries`, read when the tab is shown and after each change: on a utility
  service's page, the entries that name it (`Ehos.TemplateEntries.service_entries_of_service/2`),
  with the templates and production environments its form offers; on another application's, a
  row for each entry, with its template's name. Nil for a reader of none.
  """
  @spec assign_service_entries(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_service_entries(%{assigns: %{application: %{kind: :service}}} = socket) do
    %{current_scope: scope, application: service} = socket.assigns
    entries = TemplateEntries.service_entries_of_service(scope, service)

    socket
    |> assign(:service_entries, entries)
    |> assign(:service_entries?, entries != nil)
    |> assign(:service_entry_templates, if(entries, do: template_names(), else: []))
    |> assign(:service_entry_sources, if(entries, do: production_names(), else: []))
  end

  def assign_service_entries(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    rows = TemplateEntries.service_entries_on_application(scope, application)

    socket
    |> assign(:service_entries, rows)
    |> assign(:service_entries?, rows != nil)
  end

  defp template_names, do: Templates.names()

  defp production_names,
    do: for(e <- Environments.list_environments(), e.type == :production, do: e.name)

  # Whether the form holds what a person gave, as after a refusal: then it shows open.
  defp given?(form), do: form.params not in [nil, %{}]

  @doc "The form that adds a service entry, empty."
  @spec empty_form() :: Phoenix.HTML.Form.t()
  def empty_form, do: to_form(%{}, as: :service_entry)

  @doc """
  Decides `set_service_entry` or `remove_service_entry` on a utility service's page, says what came
  of it, and reads the entries again. An entry refused is shown again with what the form held.
  """
  @spec service_entry_event(Phoenix.LiveView.Socket.t(), String.t(), map()) ::
          Phoenix.LiveView.Socket.t()
  def service_entry_event(socket, "remove_service_entry", params) do
    # Only a row the page showed, named as the page showed it.
    case Enum.find(socket.assigns.service_entries || [], &(&1.listed.entry.id == params["entry"])) do
      nil ->
        socket
        |> put_flash(
          :error,
          "This service entry is no longer listed here. The page lists the entries again."
        )
        |> assign_service_entries()

      placed ->
        decided_event(
          socket,
          "remove_service_entry",
          {placed.template.name, placed.application},
          params
        )
    end
  end

  def service_entry_event(socket, event, params),
    do:
      decided_event(
        socket,
        event,
        {text(params, "template"), text(params, "application")},
        params
      )

  defp decided_event(socket, event, {template, application}, params) do
    %{current_scope: scope, application: %{name: service}} = socket.assigns
    decided = decided(event, scope, {template, application, service}, params)

    decided
    |> said(socket, event, {template, application, service})
    |> assign(:service_entry_form, form_after(event, decided, params))
    |> assign_service_entries()
  end

  defp decided("set_service_entry", scope, {template, application, service}, params),
    do:
      TemplateEntries.set_service_entry(
        scope,
        application,
        template,
        service,
        text(params, "source")
      )

  defp decided("remove_service_entry", scope, {template, application, service}, _params),
    do: TemplateEntries.remove_service_entry(scope, application, template, service)

  defp form_after("set_service_entry", {:error, _reason}, %{"service_entry" => %{} = given}),
    do: to_form(Map.take(given, ["template", "application", "source"]), as: :service_entry)

  defp form_after(_event, _decided, _params), do: empty_form()

  defp said({:ok, _done}, socket, "set_service_entry", {template, application, service}),
    do:
      put_flash(
        socket,
        :info,
        "You added the service entry #{service} for #{application} to the environment template " <>
          "#{template}. The next deployment of #{application} in an ephemeral environment made " <>
          "from it copies #{service} there, if that version asks for it."
      )

  defp said({:ok, _done}, socket, "remove_service_entry", {template, application, service}),
    do:
      put_flash(
        socket,
        :info,
        "You removed the service entry #{service} for #{application} from the environment " <>
          "template #{template}. The next deployment of #{application} in an ephemeral " <>
          "environment made from it withdraws the copy there."
      )

  defp said({:error, :forbidden}, socket, _event, {_template, _application, service}),
    do:
      put_flash(
        socket,
        :error,
        "You cannot change the service entries of #{service}. It needs ehos.application.deploy " <>
          "over #{service}. Ask a person who manages role bindings for a role that grants it."
      )

  defp said(
         {:error, :not_found},
         socket,
         "remove_service_entry",
         {template, application, service}
       ),
       do:
         put_flash(
           socket,
           :error,
           "The service entry #{service} for #{application} on the environment template " <>
             "#{template} is no longer there. The page lists the entries again."
         )

  defp said({:error, reason}, socket, _event, {template, application, _service}),
    do:
      put_flash(
        socket,
        :error,
        TemplateServiceEntryController.message(reason, application, template)
      )

  defp text(params, key) do
    case params do
      %{"service_entry" => %{^key => value}} when is_binary(value) -> value
      %{^key => value} when is_binary(value) -> value
      _other -> ""
    end
  end
end

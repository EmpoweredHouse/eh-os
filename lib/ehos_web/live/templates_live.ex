defmodule EhosWeb.TemplatesLive do
  @moduledoc """
  The templates ephemeral environments are made from (D-98): each one's default resource for a
  kind of need, its seed profile, its quota and limits over the installation's, which one is the
  installation's default, and which applications keep secret defaults on it (#986).

  `/templates` lists them; `/templates/new` creates one, with its resources; `/templates/:name` is
  one template, read and changed in place, section by section. `/templates/:name/edit`, its old
  address, leads there.

  Whoever may see the environments may see the templates (D-82). Changing them needs
  `ehos.environment.manage` on the whole platform: the forms and actions are shown only to its
  holders, `/templates/new` sends anyone else back to the list, and `Ehos.Environments.Templates`
  checks it again. Only resources serving non-production are offered, and the decision refuses
  any other (D-57). Which applications keep secret defaults on a template is shown as the
  secrets' own permission lets each be seen (D-103).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Cluster.Quota
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Environments.{Ephemeral, Template, Templates}
  alias Ehos.Resources
  alias Ehos.Secrets
  alias EhosWeb.ResourcesLive
  alias EhosWeb.TemplateResources

  @impl true
  def render(%{live_action: :new} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        New template
        <:subtitle>
          What an ephemeral environment made from it gets. Its quota and limits are the
          installation's until they are changed on its page.
          <.link navigate={~p"/templates"} class="underline">Back to the templates</.link>
        </:subtitle>
      </.header>

      <.form for={@form} id="template-form" phx-change="validate" phx-submit="create">
        <.input
          field={@form[:name]}
          type="text"
          label={"Name, at most #{Template.max_name_length()} characters"}
          autocomplete="off"
        />
        <.input
          field={@form[:seed_profile]}
          type="text"
          label="Seed profile, handed to each application's seed as EHOS_SEED_PROFILE (optional)"
          autocomplete="off"
        />
        <.input field={@form[:default]} type="checkbox" label="The installation's default" />

        <fieldset id="template-form-resources" class="mt-4 space-y-2">
          <legend class="text-sm text-fg-secondary">
            The resource it gets for each kind of need, among those serving non-production
          </legend>
          <p :if={@bindable_by_kind == []} id="template-form-no-resources" class="text-sm">
            No resource serving non-production is registered yet. One can be named on the template's
            page later.
          </p>
          <div :for={{kind, resources} <- @bindable_by_kind} class="w-72">
            <.input
              name={"template[resources][#{kind}]"}
              id={"template-form-resource-#{kind}"}
              type="select"
              label={kind}
              prompt="None"
              value={@chosen[kind]}
              options={Enum.map(resources, &{&1.name, &1.name})}
            />
          </div>
        </fieldset>

        <.button variant="primary" id="create-template" phx-disable-with="Creating...">
          Create
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  def render(%{live_action: :show} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        <span class="font-mono">{@template.name}</span>
        <.badge :if={@template.default} id="template-default" class="ml-2 align-middle">
          default
        </.badge>
        <:subtitle>
          What an ephemeral environment made from it from now on gets; one made before keeps what
          it was made with.
          <.link navigate={~p"/templates"} class="underline">Back to the templates</.link>
        </:subtitle>
        <:actions>
          <.button
            :if={@manage? and @secrets.listed == [] and @secrets.others == 0}
            id="template-remove"
            variant="danger"
            phx-click="remove"
            phx-value-template={@template.name}
            data-confirm="Environments made from it keep what they were made with. Remove it?"
          >
            Remove
          </.button>
        </:actions>
      </.header>

      <div class="space-y-10">
        <.section id="template-general" title="General">
          <:description>
            The seed profile each application's seed is run with, as EHOS_SEED_PROFILE, and whether
            it is the template an environment is made from when none is named.
          </:description>
          <.form
            :if={@manage?}
            for={@general_form}
            id="template-general-form"
            phx-submit="general"
            class="max-w-md"
          >
            <input type="hidden" name="general[template]" value={@template.name} />
            <.input
              field={@general_form[:seed_profile]}
              id="template-seed-profile"
              type="text"
              label="Seed profile (empty: none)"
              autocomplete="off"
            />
            <.button variant="primary" id="template-general-button">Save the seed profile</.button>
          </.form>
          <.list :if={not @manage?}>
            <:item title="Seed profile">
              <span id="template-seed-profile-text">{@template.seed_profile || "None"}</span>
            </:item>
          </.list>
          <%!-- The default moves only to a template, never away from all of them: one taken back
               from another by a form loaded before it moved, or none left, is nobody's choice. --%>
          <div id="template-default-state" class="flex items-center gap-4 text-sm">
            <span :if={@template.default}>
              It is the installation's default. Another template becomes the default in its place.
            </span>
            <span :if={not @template.default}>It is not the installation's default.</span>
            <.button
              :if={@manage? and not @template.default}
              id="template-make-default"
              class="btn btn-secondary btn-sm"
              phx-click="make_default"
              phx-value-template={@template.name}
            >
              Make it the default
            </.button>
          </div>
        </.section>

        <.section id="template-resource-bindings" title="Resources">
          <:description>
            The resource an environment made from it gets for each kind of need. Only resources
            serving non-production are offered.
          </:description>
          <.table id="template-bindings" rows={@template.bindings} align="middle">
            <:col :let={binding} label="Kind">{binding.kind}</:col>
            <:col :let={binding} label="Resource">
              <span id={"template-binding-#{binding.kind}"} class="font-mono">
                {binding.resource.name}
              </span>
            </:col>
            <:col :let={binding} :if={@manage?} label="">
              <div class="flex justify-end">
                <.button
                  id={"template-unbind-#{binding.kind}"}
                  class="btn btn-ghost btn-sm"
                  phx-click="unbind"
                  phx-value-template={@template.name}
                  phx-value-kind={binding.kind}
                >
                  Remove
                </.button>
              </div>
            </:col>
            <:empty>It names no resource yet.</:empty>
          </.table>
          <.form
            :if={@manage? and @bindable != []}
            for={@bind_form}
            id="template-bind"
            phx-submit="bind"
            class="form-row"
          >
            <input type="hidden" name="binding[template]" value={@template.name} />
            <div class="w-72">
              <.input
                name="binding[resource]"
                id="template-bind-resource"
                type="select"
                label="Resource"
                value={nil}
                options={Enum.map(@bindable, &{"#{&1.name} (#{&1.kind})", &1.name})}
              />
            </div>
            <.button id="template-bind-button">Use this resource</.button>
          </.form>
        </.section>

        <.section id="template-limits" title="Quota and limits">
          <:description>
            How much an ephemeral environment made from it may request in all, at most the
            installation's ceiling, and what each of its containers is given and may ask for. What
            is left empty is the installation's.
          </:description>
          <.form
            for={@resources_form}
            id="template-resources-form"
            phx-change="resources_change"
            phx-submit="resources"
            class="space-y-6"
          >
            <input type="hidden" name="resources[template]" value={@template.name} />
            <.quota_table
              id="template-quota"
              keys={@quota_keys}
              installation={@default_quota}
              ceiling={@ceiling}
              quota={@template.quota || %{}}
              manage?={@manage?}
            />
            <.limits_table
              :if={@limits_fields != :items}
              id="template-limits-fields"
              fields={@limits_fields}
              installation={@installation_limits}
              manage?={@manage?}
            />
            <div :if={@limits_fields == :items} id="template-limits-items" class="space-y-2">
              <p class="text-sm">
                Its limits give what these fields cannot show, which only the API sets. They are
                shown as they are, and saving here keeps them.
              </p>
              <pre class="overflow-x-auto rounded-lg border border-line-faint bg-surface-1 p-3 font-mono text-[12px]">{Jason.encode!(@template.limits, pretty: true)}</pre>
            </div>
            <.button :if={@manage?} variant="primary" id="template-resources-button">Save</.button>
          </.form>
        </.section>

        <.section id="template-secrets" title="Application secrets">
          <:description>
            The applications that keep secret defaults on it: what an ephemeral environment made
            from it gets for a secret it has no value of its own for. They are set and deleted on
            each application's page, by whoever manages its secrets, and it cannot be removed while
            any are kept.
          </:description>
          <.table
            :if={@secrets.listed != []}
            id="template-secret-applications"
            rows={@secrets.listed}
            row_id={&"template-secrets-app-#{&1.application.name}"}
          >
            <:col :let={kept} label="Application">
              <.link
                :if={kept.manageable?}
                navigate={~p"/applications/#{kept.application.name}?#{[tab: "template-defaults"]}"}
                class="font-mono underline"
              >
                {kept.application.name}
              </.link>
              <span :if={not kept.manageable?} class="font-mono">{kept.application.name}</span>
            </:col>
            <:col :let={kept} label="Defaults">{kept.secrets}</:col>
          </.table>
          <p :if={@secrets.others > 0} id="template-secrets-others" class="text-sm">
            {applications(@secrets.others)} you may not see the secrets of {if @secrets.listed == [],
              do: "keep",
              else: "also keep"} defaults on it.
          </p>
          <p
            :if={@secrets.listed == [] and @secrets.others == 0}
            id="template-secrets-none"
            class="text-sm text-fg-tertiary"
          >
            No application keeps secret defaults on it.
          </p>
        </.section>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Templates
        <:subtitle>
          What an ephemeral environment is made from: the resource it gets for each kind of need,
          the seed profile its applications fill their data with, and its quota and limits within
          the installation's. The installation's default is the template an environment is made
          from when none is named.
          <.docs_link path="architecture/operation/ephemeral-environments.md">
            Ephemeral environments and templates
          </.docs_link>
        </:subtitle>
        <:actions>
          <.button :if={@manage?} variant="primary" id="new-template" navigate={~p"/templates/new"}>
            New template
          </.button>
        </:actions>
      </.header>

      <.table id="templates" rows={@streams.templates} align="middle">
        <:col :let={{id, template}} label="Name">
          <.link
            id={"#{id}-link"}
            navigate={~p"/templates/#{template.name}"}
            class="whitespace-nowrap font-mono underline"
          >
            {template.name}
          </.link>
          <.badge :if={template.default} id={"#{id}-default"} class="ml-2">default</.badge>
        </:col>
        <:col :let={{id, template}} label="Seed profile">
          <span id={"#{id}-seed-profile"}>{template.seed_profile || "None"}</span>
        </:col>
        <:col :let={{id, template}} label="Quota and limits">
          <span :if={template.quota == nil and template.limits == nil} id={"#{id}-installation"}>
            The installation's
          </span>
          <ul :if={template.quota} id={"#{id}-quota"} class="space-y-0.5">
            <li :for={key <- TemplateResources.quota_keys(Map.keys(template.quota))}>
              {TemplateResources.label(key)} {template.quota[key]}
            </li>
          </ul>
          <span
            :if={template.quota || template.limits}
            id={"#{id}-limits"}
            class="block whitespace-nowrap text-fg-tertiary"
          >
            Limits: {if template.limits, do: "its own", else: "the installation's"}
          </span>
        </:col>
        <:col :let={{id, template}} label="Resources">
          <ul id={"#{id}-bindings"} class="space-y-1">
            <li :for={binding <- template.bindings} id={"#{id}-binding-#{binding.kind}"}>
              {binding.kind}: <span class="font-mono">{binding.resource.name}</span>
            </li>
            <li :if={template.bindings == []} class="text-fg-tertiary">None yet</li>
          </ul>
        </:col>
        <:col :let={{id, template}} label="Secrets">
          <span id={"#{id}-secrets"}>
            {if @in_use[template.id],
              do: "Kept by #{applications(@in_use[template.id])}",
              else: "None"}
          </span>
        </:col>
        <:col :let={{id, template}} :if={@manage?} label="">
          <div class="flex justify-end gap-2 whitespace-nowrap">
            <.button
              :if={not template.default}
              id={"#{id}-make-default"}
              class="btn btn-secondary btn-sm"
              phx-click="make_default"
              phx-value-template={template.name}
            >
              Make default
            </.button>
            <.button
              :if={not Map.has_key?(@in_use, template.id)}
              id={"#{id}-remove"}
              variant="danger"
              class="btn-sm"
              phx-click="remove"
              phx-value-template={template.name}
              data-confirm="Environments made from it keep what they were made with. Remove it?"
            >
              Remove
            </.button>
          </div>
        </:col>
        <:empty>
          <span id="no-templates">
            There are no templates yet. An ephemeral environment is made from one.
          </span>
        </:empty>
      </.table>
    </Layouts.app>
    """
  end

  # D-98: one row for each key the ceiling names, the only keys a template may give, beside the
  # installation's value and the ceiling; an empty field keeps the installation's.
  attr :id, :string, required: true
  attr :keys, :list, required: true
  attr :installation, :map, required: true
  attr :ceiling, :map, required: true
  attr :quota, :map, required: true
  attr :manage?, :boolean, required: true

  defp quota_table(assigns) do
    ~H"""
    <div id={@id} class="space-y-2">
      <h3 class="text-sm text-fg">Quota, for the whole environment</h3>
      <.table id={"#{@id}-rows"} rows={@keys} row_id={&"#{@id}-row-#{css_id(&1)}"} align="middle">
        <:col :let={key} label="Resource">
          <span class="text-fg">{TemplateResources.label(key)}</span>
          <span class="ml-1 font-mono text-[11px] text-fg-tertiary">{key}</span>
        </:col>
        <:col :let={key} label="Installation">{@installation[key]}</:col>
        <:col :let={key} label="This template">
          <.input
            :if={@manage?}
            name={"resources[quota][#{key}]"}
            id={"#{@id}-#{css_id(key)}"}
            type="text"
            value={shown(@quota[key])}
            placeholder={@installation[key]}
            aria-label={TemplateResources.label(key)}
            class="input input-sm w-28"
            autocomplete="off"
          />
          <span :if={not @manage?} id={"#{@id}-#{css_id(key)}-text"}>
            {@quota[key] || "The installation's"}
          </span>
        </:col>
        <:col :let={key} label="Ceiling">{@ceiling[key]}</:col>
      </.table>
    </div>
    """
  end

  # #986: a container's limits as fields, one row for each resource, which is the installation's
  # while all its fields are empty and the template's own once any is given.
  attr :id, :string, required: true
  attr :fields, :map, required: true
  attr :installation, :map, required: true
  attr :manage?, :boolean, required: true

  defp limits_table(assigns) do
    ~H"""
    <div id={@id} class="space-y-2">
      <h3 class="text-sm text-fg">Limits, for each container</h3>
      <p class="text-sm">
        A resource with every field empty is the installation's. Once one is given, the resource is
        the template's own and an empty field is not set: Kubernetes takes a default limit from the
        most, and a default request from the default limit or the least.
      </p>
      <.table
        id={"#{@id}-rows"}
        rows={TemplateResources.resources()}
        row_id={&"#{@id}-row-#{&1}"}
        align="middle"
      >
        <:col :let={resource} label="Resource">
          <span class="text-fg">{TemplateResources.resource_label(resource)}</span>
          <span
            id={"#{@id}-#{resource}-whose"}
            class="block font-mono text-[11px] text-fg-tertiary"
          >
            {if TemplateResources.own?(@fields, resource),
              do: "its own",
              else: "the installation's"}
          </span>
        </:col>
        <:col :let={resource} :for={{kind, label} <- TemplateResources.kinds()} label={label}>
          <.input
            :if={@manage?}
            name={"resources[limits][#{resource}][#{kind}]"}
            id={"#{@id}-#{resource}-#{kind}"}
            type="text"
            value={shown(@fields[resource][kind])}
            placeholder={
              if TemplateResources.own?(@fields, resource),
                do: "not set",
                else: @installation[resource][kind]
            }
            aria-label={"#{TemplateResources.resource_label(resource)}, #{label}"}
            class="input input-sm w-24"
            autocomplete="off"
          />
          <span :if={not @manage?} id={"#{@id}-#{resource}-#{kind}-text"}>
            {if TemplateResources.own?(@fields, resource),
              do: @fields[resource][kind] || "Not set",
              else: @installation[resource][kind]}
          </span>
        </:col>
      </.table>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    settings = Ephemeral.settings()

    {:ok,
     socket
     |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
     |> assign(:quota_keys, settings.ceiling |> Map.keys() |> TemplateResources.quota_keys())
     |> assign(:default_quota, Quota.filled(settings.given_quota, settings.ceiling))
     |> assign(:ceiling, settings.ceiling)
     |> assign(:installation_limits, TemplateResources.installation_fields(settings.limits))
     |> assign(:bind_form, to_form(%{}, as: :binding))
     |> assign(:resources_form, to_form(%{}, as: :resources))
     |> assign(:chosen, %{})
     |> assign(:template, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    case socket.assigns.live_action do
      :index ->
        {:noreply, socket |> assign(:page_title, "Templates") |> load()}

      # Its old address, which links and bookmarks may still hold.
      :edit ->
        {:noreply, push_navigate(socket, to: ~p"/templates/#{params["name"]}", replace: true)}

      # Creating one needs ehos.environment.manage: someone who may only see them is shown the list.
      :new when not socket.assigns.manage? ->
        {:noreply, push_navigate(socket, to: ~p"/templates")}

      :new ->
        {:noreply,
         socket
         |> assign(:page_title, "New template")
         |> assign(:form, to_form(Templates.change_template()))
         |> load()}

      # Read by load/1, which goes back to the list when there is no such template.
      :show ->
        name = params["name"]

        {:noreply,
         socket |> assign(:page_title, name) |> assign(:template, %Template{name: name}) |> load()}
    end
  end

  @impl true
  def handle_event("validate", %{"template" => %{} = params}, socket) do
    changeset = params |> created() |> Templates.change_template() |> Map.put(:action, :validate)

    {:noreply, socket |> assign(:form, to_form(changeset)) |> assign(:chosen, chosen(params))}
  end

  # #986: the template, then each resource chosen for it, each a decision of its own, as the API
  # and ehosctl make them; a binding refused leaves the template made, and its page says why.
  def handle_event("create", %{"template" => %{} = params}, socket) do
    scope = socket.assigns.current_scope

    case Templates.create(scope, created(params)) do
      {:ok, template} ->
        {:noreply,
         socket
         |> put_bindings(template, chosen(params))
         |> push_navigate(to: ~p"/templates/#{template.name}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(Map.put(changeset, :action, :insert)))
         |> assign(:chosen, chosen(params))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  # A crafted request may name anything. The capability is asked first, and a refusal recorded with
  # what was given, as the API does; then a template or resource that is not there is said so, and
  # one that is goes to the decision, which asks again (D-39).
  def handle_event("make_default", params, socket) do
    with_template(socket, "environment_template.update", params, fn template ->
      Templates.update(socket.assigns.current_scope, template, %{"default" => true})
      |> said(socket, &"#{&1.name} is the default.")
    end)
  end

  def handle_event("remove", params, socket) do
    with_template(socket, "environment_template.remove", params, fn template ->
      case Templates.remove(socket.assigns.current_scope, template) do
        {:ok, removed} when socket.assigns.live_action == :show ->
          {:noreply,
           socket
           |> put_flash(:info, "Removed #{removed.name}.")
           |> push_navigate(to: ~p"/templates")}

        result ->
          said(result, socket, &"Removed #{&1.name}.")
      end
    end)
  end

  def handle_event("general", %{"general" => %{} = params}, socket) do
    with_template(socket, "environment_template.update", params, fn template ->
      changes = Map.take(params, ["seed_profile"])

      Templates.update(socket.assigns.current_scope, template, changes)
      |> said(socket, &"#{&1.name} is saved.")
    end)
  end

  def handle_event("bind", %{"binding" => %{} = params}, socket) do
    with_template(socket, "environment_template.bind", params, fn template ->
      case Resources.get_resource_by_name(text(params, "resource")) do
        nil ->
          {:noreply, put_flash(socket, :error, "That resource is not registered.")}

        resource ->
          Templates.bind(socket.assigns.current_scope, template, resource)
          |> said(socket, &"#{template.name} gets #{resource.name} for #{&1.kind} needs.")
      end
    end)
  end

  # Whose each resource's limits are follows what is typed, before it is saved.
  def handle_event("resources_change", %{"resources" => %{} = params}, socket),
    do: {:noreply, keep_typed(socket, params)}

  def handle_event("resources_change", _params, socket), do: {:noreply, socket}

  def handle_event("resources", %{"resources" => %{} = params}, socket) do
    socket = keep_typed(socket, params)

    with_template(socket, "environment_template.update", params, fn template ->
      changes = params |> resources_given() |> Map.take(["quota", "limits"])

      case Templates.update(socket.assigns.current_scope, template, changes) do
        # Saved, the fields show what is stored, not the text typed for it.
        {:ok, _template} = saved ->
          said(
            saved,
            assign(socket, :limits_fields, :stored),
            &"#{&1.name}'s quota and limits are saved."
          )

        refused ->
          said(refused, socket, & &1.name)
      end
    end)
  end

  def handle_event("unbind", params, socket) do
    with_template(socket, "environment_template.unbind", params, fn template ->
      Templates.unbind(socket.assigns.current_scope, template, text(params, "kind"))
      |> said(socket, &"#{template.name} no longer names a #{&1.kind} resource.")
    end)
  end

  # Anything else a crafted request sends: answered, never a crash.
  def handle_event(_event, _params, socket),
    do: {:noreply, put_flash(socket, :error, "That request was not understood.")}

  defp with_template(socket, action, params, fun) do
    name = text(params, "template")
    scope = socket.assigns.current_scope

    with :ok <- Templates.may_manage(scope, action, given(action, name, params)),
         %Template{} = template <- Templates.get_template_by_name(name) do
      fun.(template)
    else
      nil -> {:noreply, socket |> put_flash(:error, refusal(:not_found)) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  # What the API records for the same refusal: a template it changes or removes by `name`, one it
  # binds in by `template`.
  defp given(action, name, _params)
       when action in ["environment_template.update", "environment_template.remove"],
       do: %{"name" => name}

  defp given(_action, _name, params), do: Map.take(params, ["template", "resource", "kind"])

  defp said({:ok, value}, socket, message),
    do: {:noreply, socket |> put_flash(:info, message.(value)) |> load()}

  defp said({:error, reason}, socket, _message),
    do: {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}

  # Each resource chosen bound in turn; the first refused stops the rest, and is said.
  # Only the kinds the form offers are read, one resource each, so a crafted form makes no more
  # decisions than there are kinds of need, nor names a resource for a kind it is not.
  defp put_bindings(socket, template, chosen) do
    scope = socket.assigns.current_scope

    refused =
      Enum.find_value(socket.assigns.bindable_by_kind, fn {kind, _resources} ->
        if name = chosen[kind], do: bind_refused(scope, template, kind, name)
      end)

    if refused,
      do:
        put_flash(
          socket,
          :error,
          "Created #{template.name}, but not all its resources: #{refused}"
        ),
      else: put_flash(socket, :info, "Created #{template.name}.")
  end

  # Why the resource named `name` was not bound to `template` for `kind`, or nil when it was.
  defp bind_refused(scope, template, kind, name) do
    with %Resources.Resource{kind: ^kind} = resource <-
           Resources.get_resource_by_name(name) || "That resource is not registered.",
         {:ok, _binding} <- Templates.bind(scope, template, resource) do
      nil
    else
      {:error, reason} -> refusal(reason)
      %Resources.Resource{} -> "#{name} is not a #{kind} resource."
      not_registered -> not_registered
    end
  end

  defp text(params, field) when is_map(params) do
    case params[field] do
      value when is_binary(value) -> value
      _missing_or_not_text -> ""
    end
  end

  defp text(_params, _field), do: ""

  # What the new-template form gives the decision: its quota and limits are the installation's.
  defp created(params), do: Map.take(params, ["name", "seed_profile", "default"])

  # The resources chosen in the new-template form, by kind, each named by text.
  defp chosen(%{"resources" => %{} = resources}) do
    for {kind, name} when is_binary(kind) and is_binary(name) and name != "" <- resources,
        into: %{},
        do: {kind, name}
  end

  defp chosen(_params), do: %{}

  # A form's quota and limits as the decision takes them: a quota's empty fields are the
  # installation's, so left out, and one with none left is nil; limits' fields are one container
  # item (`EhosWeb.TemplateResources.given/1`). A form whose limits have no fields sends none, and
  # they are kept.
  defp resources_given(params) do
    Map.new(params, fn
      {"quota", quota} -> {"quota", quota_given(quota)}
      {"limits", limits} -> {"limits", TemplateResources.given(limits)}
      other -> other
    end)
  end

  defp quota_given(quota) when is_map(quota) do
    case Map.reject(quota, fn {_key, value} -> value in [nil, ""] end) do
      empty when map_size(empty) == 0 -> nil
      given -> given
    end
  end

  defp quota_given(other), do: other

  # Only for whoever may change them: anyone else's view shows the stored limits alone.
  defp keep_typed(
         %{assigns: %{limits_fields: fields, manage?: true}} = socket,
         %{"limits" => %{} = limits}
       )
       when fields != :items,
       do: assign(socket, :limits_fields, typed(limits))

  defp keep_typed(socket, _params), do: socket

  # The limits' fields as typed, only text kept, for whose each resource is.
  # Only the resources and kinds the form has are kept, so a crafted change holds no more.
  defp typed(limits) do
    for resource <- TemplateResources.resources(),
        %{} = kinds <- [limits[resource]],
        into: %{} do
      {resource, typed_kinds(kinds)}
    end
  end

  defp typed_kinds(kinds) do
    for {kind, _label} <- TemplateResources.kinds(),
        value = kinds[kind],
        is_binary(value),
        into: %{},
        do: {kind, value}
  end

  # A field shows what was typed back, and nothing a crafted request sent that is not text.
  defp shown(value) when is_binary(value) or is_number(value), do: value
  defp shown(_other), do: nil

  defp css_id(key), do: String.replace(key, ".", "-")

  defp applications(1), do: "1 application"
  defp applications(count), do: "#{count} applications"

  # The resources a template may name, read with the templates so a class set meanwhile is seen.
  defp load(socket) do
    bindable =
      if socket.assigns.manage?,
        do: Resources.bindable(%Environment{type: :ephemeral}),
        else: []

    socket
    |> assign(:bindable, bindable)
    |> assign(:bindable_by_kind, bindable |> Enum.group_by(& &1.kind) |> Enum.sort())
    |> load_page()
  end

  # The list on its page; on a template's own, the template read again, or the list when it was
  # removed meanwhile; the new-template form has nothing more to read.
  defp load_page(%{assigns: %{live_action: :show, template: %Template{name: name}}} = socket) do
    case Templates.get_template_by_name(name) do
      nil ->
        socket |> put_flash(:error, refusal(:not_found)) |> push_navigate(to: ~p"/templates")

      template ->
        socket
        |> assign(:template, template)
        |> assign(:limits_fields, limits_fields(socket.assigns, template))
        |> assign(:secrets, Secrets.on_template(socket.assigns.current_scope, template))
        |> assign(
          :general_form,
          to_form(%{"seed_profile" => template.seed_profile}, as: :general)
        )
    end
  end

  defp load_page(%{assigns: %{live_action: :new}} = socket), do: socket

  defp load_page(socket) do
    socket
    |> assign(:in_use, Secrets.applications_by_template())
    |> stream(:templates, Templates.list_templates(), reset: true)
  end

  # The limits' fields as typed while the template's limits are as they were, so a save refused,
  # or another section saved, keeps what is being typed; its stored limits once they changed.
  defp limits_fields(
         %{template: %Template{id: id, limits: limits}, limits_fields: typed},
         template
       )
       when id == template.id and limits == template.limits and typed != :stored,
       do: typed

  defp limits_fields(_assigns, template), do: TemplateResources.fields(template.limits)

  @doc false
  @spec refusal(atom() | Ecto.Changeset.t()) :: String.t()
  def refusal(:forbidden), do: "Changing templates needs ehos.environment.manage."
  def refusal(:not_found), do: "That template no longer exists."
  def refusal(:no_binding), do: "That template names no resource of that kind."

  def refusal(:across_the_line),
    do:
      "A template names only a resource serving non-production, so no environment made from it " <>
        "reaches production's data (D-57)."

  def refusal(:not_classified), do: ResourcesLive.refusal(:not_classified)

  def refusal(:default_taken),
    do: "Another template became the default meanwhile. Try again."

  def refusal(:in_use),
    do:
      "Applications still have secrets as this template's defaults. Whoever manages each " <>
        "application's secrets deletes them first."

  # D-98: a quota or limits above the ceiling, or a seed profile that is not a word, said as the
  # field's own reason.
  def refusal(%Ecto.Changeset{errors: errors} = changeset) do
    case Enum.find(errors, fn {field, _error} -> field in [:quota, :limits, :seed_profile] end) do
      {field, {why, _opts}} -> "Its #{field_name(field)}: #{why}."
      nil -> refusal_changed(changeset)
    end
  end

  defp field_name(:seed_profile), do: "seed profile"
  defp field_name(field), do: Atom.to_string(field)

  defp refusal_changed(_changeset), do: "The template changed meanwhile. Try again."
end

defmodule EhosWeb.TemplatesLive do
  @moduledoc """
  Lists, creates and changes the templates ephemeral environments are made from (D-98): each one's
  default resource for a kind of need, its seed profile, its quota and limits over the
  installation's, which one is the installation's default, which applications keep secret
  defaults on it, and which hold role entries or a standing people agreement there (D-161), or
  service entries (D-188).

  `/installation/templates`, the installation's tab Templates (D-223), lists them;
  `/installation/templates/new` opens the form that creates one, with its resources, in the head of
  the list; `/installation/templates/:name` is one template, a page under the tab, read and changed
  in place, section by section. `/installation/templates/:name/edit`, its old address, leads there.

  Whoever may see the environments may see the templates. Changing them needs
  `ehos.environment.manage` on the whole platform: the forms and actions are shown only to its
  holders, `/installation/templates/new` sends anyone else back to the list, and
  `Ehos.Environments.Templates` checks it again. Only resources serving non-production are offered,
  and the decision refuses any other. Which applications keep secret defaults on a template is shown
  as the secrets' own permission lets each be seen; which hold role entries or a standing people
  agreement, to whoever may see something they hold there, and how many others do.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.InstallationComponents
  import EhosWeb.QuotaComponents

  alias Ehos.Cluster.Quota
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Environments.{Ephemeral, Template, Templates}
  alias Ehos.Resources
  alias Ehos.Secrets
  alias Ehos.TemplateEntries
  alias EhosWeb.Forms
  alias EhosWeb.ResourceComponents
  alias EhosWeb.ResourcesLive
  alias EhosWeb.TemplateResources

  @impl true
  def render(%{live_action: :show} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame
        object={@object}
        active="templates"
        title={@template.name}
        back={{"All environment templates", ~p"/installation/templates"}}
        patch
        switcher={switcher(@siblings, @template)}
      >
        <:actions :if={
          @manage? and @secrets.listed == [] and @secrets.others == 0 and not @holds_entries?
        }>
          <.button
            id="template-remove"
            variant="danger"
            phx-click="remove"
            phx-value-template={@template.name}
            data-confirm={"Remove the environment template #{@template.name}? Ephemeral environments made from it keep what they got. You cannot undo this."}
          >
            Remove environment template
          </.button>
        </:actions>
      </.installation_frame>

      <p id="template-summary" class="text-sm">
        <.badge :if={@template.default} id="template-default" class="mr-1 align-middle">
          default
        </.badge>
        What a new ephemeral environment from this environment template gets. An ephemeral
        environment that exists keeps what it got.
      </p>

      <div class="space-y-10">
        <.section id="template-general" title="General">
          <:description>
            The seed profile that EHOS gives to the seed of each application as EHOS_SEED_PROFILE.
            Also, if this is the default environment template.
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
              label="Seed profile"
              autocomplete="off"
            />
            <p id="template-seed-profile-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
              If empty, EHOS gives no seed profile.
            </p>
            <.button variant="primary" id="template-general-button">Save seed profile</.button>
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
              This is the default environment template. To change the default, make another
              environment template the default.
            </span>
            <span :if={not @template.default}>This is not the default environment template.</span>
            <.button
              :if={@manage? and not @template.default}
              id="template-make-default"
              class="btn btn-secondary btn-sm"
              phx-click="make_default"
              phx-value-template={@template.name}
            >
              Make default
            </.button>
          </div>
        </.section>

        <.table_card
          id="template-resource-bindings"
          title="Resources"
          count={length(@template.bindings)}
        >
          <:description>
            The resource that an ephemeral environment from this environment template gets for
            each kind of need. The list shows only resources that serve non-production
            environments.
          </:description>
          <:notice :if={@manage? and Enum.any?(@bindable, &ResourceComponents.outside?/1)}>
            <ResourceComponents.outside_notice
              id="template-outside-notice"
              resources={Enum.filter(@bindable, &ResourceComponents.outside?/1)}
            />
          </:notice>
          <:form :if={@manage? and @bindable != []}>
            <.form
              for={@bind_form}
              id="template-bind"
              phx-submit="bind"
              class="form-row"
            >
              <input type="hidden" name="binding[template]" value={@template.name} />
              <%!-- A form in a row says a refusal in a line under the row (DESIGN.md). --%>
              <div class="w-72">
                <.input
                  name={@bind_form[:resource].name}
                  id="template-bind-resource"
                  value={@bind_form[:resource].value}
                  type="select"
                  label="Resource"
                  options={
                    Enum.map(@bindable, &{"#{ResourceComponents.label(&1)}, #{&1.kind}", &1.name})
                  }
                  class={"w-full select#{if Forms.errors(@bind_form, :resource) != [], do: " select-error"}"}
                />
              </div>
              <.button id="template-bind-button">Use this resource</.button>
              <.field_errors
                id="template-bind-resource-errors"
                errors={Forms.errors(@bind_form, :resource)}
                class="basis-full -mt-1"
              />
            </.form>
          </:form>
          <:empty>
            No resources. A resource shows here when a person chooses one for this environment
            template.
          </:empty>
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
                  Remove resource
                </.button>
              </div>
            </:col>
          </.table>
        </.table_card>

        <.section id="template-limits" title="Quota and limits">
          <:description>
            The quota limits what an ephemeral environment from this environment template can
            request in total. The limits set what each container gets and can ask for. An empty
            quota field takes the value of the installation. A resource takes the limits of the
            installation only if all its limit fields are empty. A value cannot be more than the
            ceiling of the installation.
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
              errors={Forms.errors(@resources_form, :quota)}
            />
            <.limits_table
              :if={@limits_fields != :items}
              id="template-limits-fields"
              fields={@limits_fields}
              installation={@installation_limits}
              manage?={@manage?}
              errors={Forms.errors(@resources_form, :limits)}
            />
            <div :if={@limits_fields == :items} id="template-limits-items" class="space-y-2">
              <p class="text-sm">
                The limits of this environment template contain values that these fields cannot
                show. Only the API can set such values. A save here keeps them.
              </p>
              <pre class="overflow-x-auto rounded-lg border border-line-faint bg-surface-1 p-3 font-mono text-[12px]">{Jason.encode!(@template.limits, pretty: true)}</pre>
            </div>
            <.button :if={@manage?} variant="primary" id="template-resources-button">
              Save quota and limits
            </.button>
          </.form>
        </.section>

        <.table_card
          id="template-secrets"
          title="Secrets for ephemeral environments"
          count={length(@secrets.listed)}
        >
          <:description>
            Applications can have values of their secrets for the ephemeral environments made from
            this environment template. An ephemeral environment gets such a value if it has no value
            of its own. A person who manages the secrets of an application sets these values on the
            page of the application. You cannot remove this environment template while an
            application has a value here.
          </:description>
          <:empty>
            <span :if={@secrets.others == 0} id="template-secrets-none">
              No application has a value of its secrets for this environment template.
            </span>
            <span :if={@secrets.others > 0} id="template-secrets-others">
              {others_said(@secrets)}
            </span>
          </:empty>
          <:foot :if={@secrets.listed != [] and @secrets.others > 0}>
            <span id="template-secrets-others">{others_said(@secrets)}</span>
          </:foot>
          <.table
            id="template-secret-applications"
            rows={@secrets.listed}
            row_id={&"template-secrets-app-#{&1.application.name}"}
            row_link={&if(&1.manageable?, do: previews_link(&1.application, @template))}
            row_label={&"Previews of #{&1.application.name}"}
          >
            <:col :let={kept} label="Application">
              <span class="font-mono text-fg">{kept.application.name}</span>
            </:col>
            <:col :let={kept} label="Secrets with a value">{kept.secrets}</:col>
          </.table>
        </.table_card>

        <.table_card
          id="template-entries"
          title="Role entries, people agreements and service entries"
          count={length(@entries.listed)}
        >
          <:description>
            Applications can have role entries, a standing people agreement and service entries
            here. An ephemeral environment made from this environment template can get role
            bindings from the role entries and the people agreement, and copies of utility services
            from the service entries, unless the person who made it cleared that choice. The page
            of the application says when it gets them, and EHOS checks each one again then. A
            person who manages the role bindings of an application sets its role entries there, a
            people manager its standing people agreement, and a person who can deploy a utility
            service its service entries on the page of the service. You cannot remove this
            environment template while an application has any of them here.
          </:description>
          <:empty>
            <span :if={@entries.others == 0} id="template-entries-none">
              No application has a role entry, a standing people agreement or a service entry on
              this environment template.
            </span>
            <span :if={@entries.others > 0} id="template-entries-others">
              {entries_others_said(@entries)}
            </span>
          </:empty>
          <:foot :if={@entries.listed != [] and @entries.others > 0}>
            <span id="template-entries-others">{entries_others_said(@entries)}</span>
          </:foot>
          <.table
            id="template-entry-applications"
            rows={@entries.listed}
            row_id={&"template-entries-app-#{&1.application.name}"}
            row_link={&previews_link(&1.application, @template)}
            row_label={&"Previews of #{&1.application.name}"}
          >
            <:col :let={held} label="Application">
              <span class="font-mono text-fg">{held.application.name}</span>
            </:col>
            <:col :let={held} label="Role entries">
              <span id={"template-entries-count-#{held.application.name}"}>
                {held.role_entries}
              </span>
            </:col>
            <:col :let={held} label="Standing people agreement">
              <span id={"template-entries-agreed-#{held.application.name}"}>
                {agreement_said(held.agreement?)}
              </span>
            </:col>
            <:col :let={held} label="Service entries">
              <span id={"template-service-entries-#{held.application.name}"}>
                {held.service_entries}
              </span>
            </:col>
          </.table>
        </.table_card>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="templates" />

      <.table_card id="templates" title="Environment templates" count={@template_count}>
        <:description>
          An environment template sets what an ephemeral environment gets: a resource for each kind
          of need, a seed profile, a quota and limits. EHOS uses the default environment template
          when a person does not choose one.
          <.docs_link path="architecture/operation/ephemeral-environments.md">
            Ephemeral environments and environment templates
          </.docs_link>
        </:description>
        <:actions :if={@manage?}>
          <.button variant="primary" id="new-template" patch={~p"/installation/templates/new"}>
            New environment template
          </.button>
        </:actions>
        <:form :if={@live_action == :new}>
          <p id="template-form-explained" class="mb-3 text-sm">
            The quota and limits of the installation apply until you change them on the page of
            the environment template.
          </p>
          <.form for={@form} id="template-form" phx-change="validate" phx-submit="create">
            <.input
              field={@form[:name]}
              type="text"
              label="Name"
              autocomplete="off"
            />
            <p id="template-form-name-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
              Format: at most {Template.max_name_length()} characters.
            </p>
            <.input
              field={@form[:seed_profile]}
              type="text"
              label="Seed profile"
              autocomplete="off"
            />
            <p id="template-form-seed-profile-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
              EHOS gives this value to the seed of each application as EHOS_SEED_PROFILE. If empty,
              EHOS gives no seed profile.
            </p>
            <.input field={@form[:default]} type="checkbox" label="Default environment template" />
            <p id="template-form-default-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
              EHOS uses the default environment template when a person does not choose one.
            </p>

            <fieldset id="template-form-resources" class="mt-4 space-y-2">
              <legend class="text-sm text-fg-secondary">
                Resources
              </legend>
              <p class="text-[13px] text-fg-tertiary">
                The resource that an ephemeral environment gets for each kind of need. The list shows
                only resources that serve non-production environments.
              </p>
              <p :if={@bindable_by_kind == []} id="template-form-no-resources" class="text-sm">
                No registered resource serves non-production environments. You can add a resource later,
                on the page of the environment template.
              </p>
              <div :for={{kind, resources} <- @bindable_by_kind} class="w-72">
                <.input
                  name={"template[resources][#{kind}]"}
                  id={"template-form-resource-#{kind}"}
                  type="select"
                  label={kind}
                  prompt="None"
                  value={@chosen[kind]}
                  options={Enum.map(resources, &{ResourceComponents.label(&1), &1.name})}
                />
              </div>
            </fieldset>

            <div class="flex flex-wrap gap-2">
              <.button variant="primary" id="create-template" phx-disable-with="Creating...">
                Create environment template
              </.button>
              <.button id="cancel-template" patch={~p"/installation/templates"}>Cancel</.button>
            </div>
          </.form>
        </:form>
        <:empty>
          <span id="no-templates">
            No environment templates. An environment template shows here when a person creates it
            with New environment template.
          </span>
        </:empty>
        <.table
          id="template-list"
          rows={@streams.templates}
          align="middle"
          row_link={
            fn {_id, template} -> {:navigate, ~p"/installation/templates/#{template.name}"} end
          }
          row_label={fn {_id, template} -> template.name end}
        >
          <:col :let={{id, template}} label="Name">
            <span class="whitespace-nowrap font-mono text-fg">{template.name}</span>
            <.badge :if={template.default} id={"#{id}-default"} class="ml-2">default</.badge>
          </:col>
          <:col :let={{id, template}} label="Seed profile">
            <span id={"#{id}-seed-profile"}>{template.seed_profile || "None"}</span>
          </:col>
          <:col :let={{id, template}} label="Quota and limits">
            <span :if={template.quota == nil and template.limits == nil} id={"#{id}-installation"}>
              From the installation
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
              Limits: {if template.limits, do: "its own", else: "from the installation"}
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
                do: "Values of #{applications(@in_use[template.id])}",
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
                :if={
                  not Map.has_key?(@in_use, template.id) and
                    not MapSet.member?(@holding_entries, template.id)
                }
                id={"#{id}-remove"}
                variant="danger"
                class="btn-sm"
                phx-click="remove"
                phx-value-template={template.name}
                data-confirm={"Remove the environment template #{template.name}? Ephemeral environments made from it keep what they got. You cannot undo this."}
              >
                Remove
              </.button>
            </div>
          </:col>
        </.table>
      </.table_card>
    </Layouts.app>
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
     |> assign(:bind_form, form_of(:bind_form, %{}, []))
     |> assign(:resources_form, form_of(:resources_form, %{}, []))
     |> assign(:chosen, %{})
     |> assign(:template, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    case socket.assigns.live_action do
      :index ->
        {:noreply, socket |> assign(:page_title, "Environment templates") |> load()}

      # Its old address, which links and bookmarks may still hold.
      :edit ->
        {:noreply,
         push_navigate(socket, to: ~p"/installation/templates/#{params["name"]}", replace: true)}

      # Creating one needs ehos.environment.manage: someone who may only see them is shown the list.
      :new when not socket.assigns.manage? ->
        {:noreply, push_navigate(socket, to: ~p"/installation/templates")}

      :new ->
        {:noreply,
         socket
         |> assign(:page_title, "New environment template")
         |> assign(:form, to_form(Templates.change_template()))
         |> load()}

      # Read by load/1, which goes back to the list when there is no such template.
      :show ->
        name = params["name"]

        {:noreply,
         socket
         |> assign(:page_title, "#{name} · #{Ehos.Installation.display_name()}")
         |> assign(:template, %Template{name: name})
         |> load()}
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
         |> push_navigate(to: ~p"/installation/templates/#{template.name}")}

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
      |> said(socket, &"#{&1.name} is now the default environment template.")
    end)
  end

  def handle_event("remove", params, socket) do
    with_template(socket, "environment_template.remove", params, fn template ->
      case Secrets.remove_template(socket.assigns.current_scope, template) do
        {:ok, removed} when socket.assigns.live_action == :show ->
          {:noreply,
           socket
           |> put_flash(:info, "You removed the environment template #{removed.name}.")
           |> push_navigate(to: ~p"/installation/templates")}

        result ->
          said(result, socket, &"You removed the environment template #{&1.name}.")
      end
    end)
  end

  def handle_event("general", %{"general" => %{} = params}, socket) do
    with_template(socket, "environment_template.update", params, fn template ->
      changes = Map.take(params, ["seed_profile"])

      Templates.update(socket.assigns.current_scope, template, changes)
      |> said(socket, &"You saved the seed profile of #{&1.name}.", {:general_form, params})
    end)
  end

  def handle_event("bind", %{"binding" => %{} = params}, socket) do
    with_template(socket, "environment_template.bind", params, fn template ->
      name = text(params, "resource")

      Resources.bind_template_named(socket.assigns.current_scope, template, name)
      |> said(
        socket,
        &"The environment template #{template.name} now gives #{name} for #{&1.kind} needs.",
        {:bind_form, params}
      )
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
            &"You saved the quota and limits of #{&1.name}.",
            {:resources_form, params}
          )

        refused ->
          said(refused, socket, & &1.name, {:resources_form, params})
      end
    end)
  end

  def handle_event("unbind", params, socket) do
    with_template(socket, "environment_template.unbind", params, fn template ->
      Templates.unbind(socket.assigns.current_scope, template, text(params, "kind"))
      |> said(
        socket,
        &"The environment template #{template.name} no longer gives a #{&1.kind} resource."
      )
    end)
  end

  # Anything else a crafted request sends: answered, never a crash.
  def handle_event(_event, _params, socket),
    do: {:noreply, put_flash(socket, :error, "EHOS did not understand that request.")}

  defp with_template(socket, action, params, fun) do
    name = text(params, "template")
    scope = socket.assigns.current_scope

    with :ok <- Templates.may_manage(scope, action, given(action, name, params)),
         %Template{} = template <- Templates.get_template_by_name(name) do
      fun.(template)
    else
      nil -> said({:error, :not_found}, socket, & &1)
      {:error, reason} -> said({:error, reason}, socket, & &1)
    end
  end

  # What the API records for the same refusal: a template it changes or removes by `name`, one it
  # binds in by `template`.
  defp given(action, name, _params)
       when action in ["environment_template.update", "environment_template.remove"],
       do: %{"name" => name}

  defp given(_action, _name, params), do: Map.take(params, ["template", "resource", "kind"])

  # Each decision empties what the forms said of an earlier one.
  defp said({:ok, value}, socket, message),
    do: {:noreply, socket |> unrefused() |> put_flash(:info, message.(value)) |> load()}

  defp said({:error, reason}, socket, _message),
    do: {:noreply, socket |> unrefused() |> put_flash(:error, refusal(reason)) |> load()}

  # A form's decision: refused for one of its fields, the reason is said under that field while
  # the page still shows it, and in the flash otherwise.
  defp said({:ok, _value} = done, socket, message, {_form, _params}),
    do: said(done, socket, message)

  defp said({:error, reason}, socket, _message, {form, params}) do
    socket = socket |> unrefused() |> load()

    case {fields_refused(socket, form, reason), shown?(socket, form)} do
      {[_ | _] = errors, true} -> {:noreply, assign(socket, form, form_of(form, params, errors))}
      _whole -> {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  defp unrefused(socket) do
    Enum.reduce([:bind_form, :resources_form], socket, &assign(&2, &1, form_of(&1, %{}, [])))
  end

  defp form_of(:general_form, params, errors),
    do: Forms.form(%{seed_profile: :string}, params, as: :general, errors: errors)

  defp form_of(:bind_form, params, errors),
    do: Forms.form(%{resource: :string}, params, as: :binding, errors: errors)

  # The quota's and the limits' fields are tables of their own; only their errors are the form's.
  defp form_of(:resources_form, _params, errors),
    do: Forms.form(%{quota: :map, limits: :map}, %{}, as: :resources, errors: errors)

  # The fields of the form that the page shows: limits the fields cannot show have no field to say
  # their refusal under, so it is said in the flash.
  defp fields_refused(socket, form, %Ecto.Changeset{errors: errors}) do
    # Under the fields only when the page shows each one refused; otherwise all in the flash.
    if Enum.all?(errors, fn {field, _error} -> field in shown_fields(socket, form) end),
      do: for({field, error} <- errors, do: {field, said_of(field, error)}),
      else: []
  end

  defp fields_refused(_socket, :bind_form, reason)
       when reason in [:across_the_line, :not_classified, :not_listed, :gone, :not_registered],
       do: [resource: refusal(reason)]

  defp fields_refused(_socket, _form, _reason), do: []

  defp all_fields(:general_form), do: [:seed_profile]
  defp all_fields(_form), do: [:quota, :limits]

  defp shown_fields(%{assigns: %{limits_fields: :items}}, :resources_form), do: [:quota]
  defp shown_fields(_socket, form), do: all_fields(form)

  # Whether the page, read again, still shows the form.
  defp shown?(%{assigns: %{manage?: true, live_action: :show}} = socket, :bind_form),
    do: socket.assigns.bindable != []

  defp shown?(%{assigns: %{manage?: true, live_action: :show}}, _form), do: true
  defp shown?(_socket, _form), do: false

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
          "You created the environment template #{template.name}. " <>
            "EHOS did not add all its resources. #{refused}"
        ),
      else: put_flash(socket, :info, "You created the environment template #{template.name}.")
  end

  # Why the resource named `name` was not bound to `template` for `kind`, or nil when it was.
  defp bind_refused(scope, template, kind, name) do
    case Resources.bind_template_named(scope, template, name, kind) do
      {:ok, _binding} -> nil
      {:error, :other_kind} -> "#{name} is not a #{kind} resource."
      {:error, reason} -> refusal(reason)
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
      {"quota", quota} -> {"quota", TemplateResources.quota_given(quota)}
      {"limits", limits} -> {"limits", TemplateResources.given(limits)}
      other -> other
    end)
  end

  # Only for whoever may change them: anyone else's view shows the stored limits alone.
  defp keep_typed(
         %{assigns: %{limits_fields: fields, manage?: true}} = socket,
         %{"limits" => %{} = limits}
       )
       when fields != :items,
       do: assign(socket, :limits_fields, TemplateResources.typed(limits))

  defp keep_typed(socket, _params), do: socket

  defp applications(1), do: "1 application"
  defp applications(count), do: "#{count} applications"

  # The applications with values here whose secrets the reader cannot see, after those they can.
  defp others_said(%{listed: listed, others: others}) do
    also = if listed == [], do: "", else: "also "
    have = if others == 1, do: "has", else: "have"
    "#{applications(others)} #{also}#{have} values here. You cannot see their secrets."
  end

  # Shown only to a people manager, as the application's page shows it.
  defp agreement_said(true), do: "Yes"
  defp agreement_said(false), do: "No"
  defp agreement_said(nil), do: ""

  # The applications with role entries or an agreement here that the reader cannot set them for.
  defp entries_others_said(%{listed: listed, others: others}) do
    also = if listed == [], do: "", else: "also "
    have = if others == 1, do: "has", else: "have"

    "#{applications(others)} #{also}#{have} role entries, a standing people agreement or " <>
      "service entries here that you cannot see."
  end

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
        socket
        |> put_flash(:error, refusal(:not_found))
        |> push_navigate(to: ~p"/installation/templates")

      template ->
        socket
        |> assign(:template, template)
        |> assign(:limits_fields, limits_fields(socket.assigns, template))
        |> assign(:secrets, Secrets.on_template(socket.assigns.current_scope, template))
        |> assign(:entries, TemplateEntries.on_template(socket.assigns.current_scope, template))
        |> assign(:holds_entries?, Templates.holds_entries?(template))
        # Read with the template, so the switcher marks the default that a decision here made.
        |> assign(:siblings, Templates.list_templates())
        |> assign(
          :general_form,
          form_of(:general_form, %{"seed_profile" => template.seed_profile}, [])
        )
    end
  end

  defp load_page(socket) do
    templates = Templates.list_templates()

    socket
    |> assign(:in_use, Secrets.applications_by_template())
    |> assign(:holding_entries, Templates.holding_entries())
    |> assign(:template_count, length(templates))
    |> stream(:templates, templates, reset: true)
  end

  # The other environment templates, for the switcher in the line of one under the tabs.
  defp switcher(siblings, template) do
    %{
      sections: [
        {"Environment templates",
         for(
           sibling <- siblings,
           do: %{
             id: sibling.name,
             label: sibling.name,
             to: ~p"/installation/templates/#{sibling.name}",
             state: sibling.default && "Default"
           }
         )}
      ],
      current: template.name,
      all: {"All environment templates", ~p"/installation/templates"}
    }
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

  @doc """
  The sentence the Templates page says for a refusal, which EHOS's API answers with too.
  """
  @spec refusal(atom() | Ecto.Changeset.t()) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot change environment templates. " <>
        "Ask a person who manages role bindings for a role that grants " <>
        "ehos.environment.manage."

  def refusal(:not_found), do: "That environment template no longer exists."
  def refusal(:not_registered), do: "That resource is not registered."
  def refusal(:no_binding), do: "That environment template gives no resource of that kind."

  def refusal(:across_the_line),
    do:
      "An environment template can give only a resource that serves non-production " <>
        "environments. This keeps the data of production away from ephemeral environments."

  def refusal(:not_classified), do: ResourcesLive.refusal(:not_classified)
  def refusal(:not_listed), do: ResourcesLive.refusal(:not_listed)
  def refusal(:gone), do: ResourcesLive.refusal(:gone)

  def refusal(:default_taken),
    do: "Another environment template became the default at the same time. Try again."

  def refusal(:in_use),
    do:
      "This environment template still holds values of secrets, role entries, people " <>
        "agreements or service entries of applications, so EHOS did not remove it. A person " <>
        "who manages each of them removes them first."

  # D-98: a quota or limits above the ceiling, or a seed profile that is not a word, said as the
  # field's own reason.
  def refusal(%Ecto.Changeset{errors: errors} = changeset) do
    case Enum.find(errors, fn {field, _error} -> field in [:quota, :limits, :seed_profile] end) do
      {field, error} -> said_of(field, error)
      nil -> refusal_changed(changeset)
    end
  end

  defp said_of(field, error), do: "Check the #{field_name(field)}: #{Forms.message(error)}."

  # The Previews tab of an application, where its defaults on each environment template are set.
  # #2386: the application's Previews tab on this environment template.
  defp previews_link(application, template),
    do: {:navigate, ~p"/applications/#{application.name}/previews?#{[template: template.name]}"}

  defp field_name(:seed_profile), do: "seed profile"
  defp field_name(field), do: Atom.to_string(field)

  defp refusal_changed(_changeset),
    do: "The environment template changed while you edited it. Try again."
end

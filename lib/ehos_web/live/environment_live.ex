defmodule EhosWeb.EnvironmentLive do
  @moduledoc """
  A page under the installation's tab Environments (D-223), at `/environments/:name`, with a
  switcher to the other environments. It shows one environment: its type, its namespace, what the
  operator reported about it, and its removal (D-55, D-58).

  Open to whoever holds a platform capability at any scope, as the list is; the operator's
  message, which can quote the API server, only to those who manage environments. Removing needs
  `ehos.environment.manage` on the whole platform, and is refused while anything names the
  environment. What the operator reported is read as the list reads it, in a task.

  Its resources: the default resource for a database there, and each application's own,
  with its schema. Binding and removing a binding need `ehos.resource.manage` on the whole
  platform, and only resources serving the environment's class are offered;
  `Ehos.Resources` checks both again.

  What is deployed there: each application's deployment in force, for those who may see
  that application's deployments there (`Ehos.Deployments.deployed/2`), so an application's name
  is shown only to whom its page would show it, read again when a deployment there moves.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.EnvironmentComponents
  import EhosWeb.InstallationComponents
  import EhosWeb.QuotaComponents

  alias Ehos.Deployments
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.{Ephemeral, Quotas}
  alias Ehos.Resources
  alias EhosWeb.{EnvironmentsLive, Forms, ResourceComponents, ResourcesLive, TemplateResources}

  # How often the operator's report is read again while the page is open.
  @refresh_ms 5_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame
        object={@object}
        active="environments"
        title={@environment.name}
        path={[{"Environments", ~p"/environments"}]}
        switcher={switcher(@siblings, @environment)}
      >
        <:actions :if={@landscape?}>
          <%!-- D-123 (#799): offered to whom it opens for. --%>
          <.button
            id="environment-landscape"
            navigate={~p"/landscape?#{[environment: @environment.name]}"}
          >
            <.icon name="hero-share" class="size-4" /> Landscape
          </.button>
        </:actions>
      </.installation_frame>

      <p id="environment-summary" class="text-sm">
        The state of this {@environment.type} environment, the deployments in it, and the
        resources that hold the data of its applications.
        <.docs_link path="architecture/operation/environments.md">Environments</.docs_link>
      </p>

      <.resource_form
        :if={@setting}
        setting={@setting}
        environment={@environment}
        default={@default}
        default_form={@default_form}
        override_form={@override_form}
        applications={@applications}
        bindable={@bindable}
        serves={@serves}
      />

      <%= if is_nil(@setting) do %>
        <.list>
          <:item title="Type">{@environment.type}</:item>
          <:item title="Namespace">
            <span id="environment-namespace" class="font-mono">
              {Ehos.Cluster.environment_namespace(@environment.name)}
            </span>
          </:item>
          <:item title="State">
            <.status_badge id="environment-state" state={@state} />
          </:item>
          <:item
            :if={@manage? and is_map(@state) and @state.message}
            title="Message from the operator"
          >
            <span id="environment-message">{@state.message}</span>
          </:item>
          <:item title="Created">
            {Calendar.strftime(@environment.inserted_at, "%Y-%m-%d %H:%M UTC")}
          </:item>
          <:item :if={@environment.application} title="Belongs to">
            <span id="environment-application">{@environment.application.name}</span>
          </:item>
          <:item :if={@environment.template} title="Environment template">
            <span id="environment-template">{@environment.template.name}</span>
          </:item>
          <:item :if={@environment.expires_at} title="Expires">
            <span id="environment-expires" class="eh-record">
              {Calendar.strftime(@environment.expires_at, "%Y-%m-%d %H:%M UTC")}
            </span>
          </:item>
        </.list>

        <.form
          :if={@extend?}
          for={@extend_form}
          id="extend-environment"
          phx-submit="extend"
          class="form-row gap-2"
        >
          <%!-- A form in a row says a refusal in a line under the row (DESIGN.md). --%>
          <.input
            name={@extend_form[:hours].name}
            id={@extend_form[:hours].id}
            value={@extend_form[:hours].value}
            type="number"
            min="1"
            max={@max_hours}
            label="Hours from now"
            class={"w-full input#{if Forms.errors(@extend_form, :hours) != [], do: " input-error"}"}
          />
          <.button id="extend-button" class="btn btn-secondary">Extend environment</.button>
          <.field_errors
            id={"#{@extend_form[:hours].id}-errors"}
            errors={Forms.errors(@extend_form, :hours)}
            class="basis-full -mt-1"
          />
          <p id="extend-help" class="basis-full text-[13px] text-fg-tertiary">
            EHOS sets the expiry to this many hours from now. If empty, the default of the
            installation applies. Format: whole hours, from 1 to {@max_hours}.
          </p>
        </.form>

        <.table_card id="environment-deployments" title="Deployed here" count={@deployed_count}>
          <:description>
            The deployment in force of each application in {@environment.name}. The list shows
            only the applications whose deployments you can see here.
          </:description>
          <:empty>
            <span id="nothing-deployed">
              No deployments that you can see. A deployment shows here when a person or a
              pipeline deploys an application to this environment.
            </span>
          </:empty>

          <.table id="deployed" rows={@streams.deployed}>
            <:col :let={{_id, row}} label="Application">
              <.link navigate={
                ~p"/applications/#{row.application.name}?#{[environment: @environment.name]}"
              }>
                {row.application.name}
              </.link>
            </:col>
            <:col :let={{_id, row}} label="Image">
              <span class="font-mono text-xs break-all">{row.deployment.image}</span>
            </:col>
            <:col :let={{_id, row}} label="State">
              <.badge id={"deployed-#{row.application.name}-state"}>{row.deployment.state}</.badge>
            </:col>
            <:col :let={{_id, row}} label="Deployed">
              <span class="eh-record whitespace-nowrap">
                {Calendar.strftime(row.deployment.inserted_at, "%Y-%m-%d %H:%M UTC")}
              </span>
            </:col>
          </.table>
        </.table_card>

        <.delivery id="environment-delivery" state={@state} applications={@visible} />

        <.parked
          id="environment-parked"
          state={@state}
          applications={@visible}
          deployable={@deployable}
        />

        <.section id="environment-resources" title="Resources">
          <:description>
            Each application here keeps its PostgreSQL data in a schema of its own on one
            resource. The schema has an owner role and a runtime role. After the first deployment
            of an application, its resource does not change. A new default resource does not move
            its data.
          </:description>

          <ResourceComponents.outside_notice
            :if={@outside != []}
            id="environment-outside-notice"
            resources={@outside}
            class="mb-4"
          />

          <.resource_panel
            title="Default resource"
            about="An application without a resource of its own gets this resource at its first deployment."
          >
            <div class="flex flex-wrap items-center justify-between gap-3">
              <div class="min-w-0">
                <span :if={@default} id="default-resource" class="font-mono text-[13.5px] text-fg">
                  {@default.resource.name}
                </span>
                <span
                  :if={is_nil(@default)}
                  id="default-resource"
                  class="text-[13.5px] text-fg-secondary"
                >
                  None. EHOS refuses a deployment that needs a database, unless the application
                  has its own resource here.
                </span>
                <span
                  :if={@default_used?}
                  id="default-used"
                  class="mt-0.5 block text-[13px] text-fg-tertiary"
                >
                  A deployment uses this resource. You cannot change it.
                </span>
              </div>
              <.button
                :if={@manage_resources? and @default != nil and not @default_used?}
                id="unbind-default"
                class="btn btn-secondary btn-sm"
                phx-click="unbind"
                phx-value-id={@default.id}
                data-confirm="Remove the default resource? EHOS then refuses a deployment that needs a database, unless the application has its own resource here. You can set a default resource again."
              >
                Remove default resource
              </.button>
            </div>

            <:form :if={@manage_resources? and not @default_used?}>
              <.button
                id="new-default-resource"
                class="btn btn-secondary btn-sm"
                patch={~p"/environments/#{@environment.name}?#{[set: "default"]}"}
              >
                {if(@default, do: "Change default resource", else: "Set default resource")}
              </.button>
            </:form>
          </.resource_panel>

          <%!-- An application's name is for those who manage its bindings: the list of applications
        needs ehos.application.register. --%>
          <.resource_panel
            :if={@manage_resources?}
            title="Resources of applications"
            about="A person gives an application its own resource here, or EHOS keeps the resource of its first deployment. You can remove a resource binding that no deployment used."
          >
            <.table id="application-resources" rows={@streams.overrides} align="middle">
              <:col :let={{_id, binding}} label="Application">{binding.application.name}</:col>
              <:col :let={{_id, binding}} label="Resource">
                <span class="font-mono">{binding.resource.name}</span>
              </:col>
              <:col :let={{_id, binding}} label="Schema">
                <span class="font-mono">{binding.schema}</span>
              </:col>
              <:col :let={{id, binding}} label="">
                <div class="flex justify-end">
                  <span :if={binding.used_at} id={"#{id}-used"} class="text-[13px] text-fg-tertiary">
                    A deployment uses it
                  </span>
                  <.button
                    :if={is_nil(binding.used_at)}
                    id={"#{id}-unbind"}
                    class="btn btn-secondary btn-sm"
                    phx-click="unbind"
                    phx-value-id={binding.id}
                    data-confirm={unbind_confirmation(binding, @default)}
                  >
                    Remove resource binding
                  </.button>
                  <%!-- #1682 (D-170): data on a database outside, dropped on purpose. --%>
                  <.button
                    :if={binding.data_ready_at && binding.resource.provider == "external"}
                    id={"#{id}-data-dropped"}
                    class="btn btn-secondary btn-sm ml-3"
                    phx-click="data_dropped"
                    phx-value-id={binding.id}
                    data-confirm={data_dropped_confirmation(binding)}
                  >
                    Start again without data
                  </.button>
                </div>
              </:col>
              <:empty>
                <span id="no-application-resources">
                  No resource bindings of applications. A resource binding shows here when a
                  person gives an application a resource, or when an application is first deployed
                  here.
                </span>
              </:empty>
            </.table>

            <:form :if={@applications != []}>
              <.button
                id="new-application-resource"
                class="btn btn-secondary btn-sm"
                patch={~p"/environments/#{@environment.name}?#{[set: "application"]}"}
              >
                Give an application a resource
              </.button>
            </:form>
          </.resource_panel>
        </.section>
        <.section
          :if={@environment.type != :ephemeral}
          id="environment-quota"
          title="Quota and limits"
        >
          <:description>
            The quota limits what all applications here can request in total. The limits set what
            each container gets and can ask for. An empty quota field takes the value of the
            installation. A resource takes the limits of the installation only if all its limit
            fields are empty. A value cannot be more than the ceiling, which the installation
            administrator sets.
            <span class="mt-1 block">
              When you save, EHOS changes the namespace at once. Running pods continue to run. EHOS
              refuses a later deployment that does not fit.
            </span>
          </:description>
          <p
            :if={@manage? and is_map(@state) and is_binary(@state[:clamped])}
            id="environment-quota-clamped"
            class="text-sm"
          >
            The ceiling of the installation is lower than the quota of this environment. The
            operator applies less: {@state.clamped}
          </p>
          <p :if={@no_longer_fit != []} id="environment-quota-no-longer-fit" class="text-sm">
            The next deployment of {Enum.join(@no_longer_fit, ", ")} does not fit this quota. Its
            pods continue to run. EHOS refuses its deployments until the quota or its requests
            change.
          </p>
          <.form
            for={@quota_form}
            id="environment-quota-form"
            phx-submit="quota"
            class="space-y-6"
          >
            <.quota_table
              id="environment-quota-table"
              keys={@quota_keys}
              installation={@installation_quota}
              ceiling={@ceiling}
              quota={@quota_fields}
              manage?={@manage?}
              own_label="This environment"
              errors={Forms.errors(@quota_form, :quota)}
            />
            <.limits_table
              :if={@limits_fields != :items}
              id="environment-limits-fields"
              fields={@limits_fields}
              installation={@installation_limits}
              manage?={@manage?}
              owner="environment"
              errors={Forms.errors(@quota_form, :limits)}
            />
            <div :if={@limits_fields == :items} id="environment-limits-items" class="space-y-2">
              <p class="text-sm">
                The limits of this environment contain values that these fields cannot show. Only
                the API can set such values. A save here keeps them.
              </p>
              <pre class="overflow-x-auto rounded-lg border border-line-faint bg-surface-1 p-3 font-mono text-[12px]">{Jason.encode!(@environment.limits, pretty: true)}</pre>
            </div>
            <.button :if={@manage?} variant="primary" id="environment-quota-button">
              Save quota and limits
            </.button>
          </.form>
        </.section>

        <.section :if={@remove?} id="environment-removal" title="Remove this environment">
          <:description>
            The operator deletes the namespace of the environment and everything that runs in it.
            <span id="environment-removal-whose">{whose(@environment)}</span>
            You cannot undo this. Type the name, <span class="font-mono">{@environment.name}</span>, to remove the environment.
          </:description>
          <.form for={@remove_form} id="remove-environment" phx-submit="remove">
            <.input
              field={@remove_form[:confirm]}
              type="text"
              label="Name of the environment"
              autocomplete="off"
            />
            <.button id="remove-button" variant="danger">Remove environment</.button>
          </.form>
        </.section>
      <% end %>
    </Layouts.app>
    """
  end

  # The other environments, production first, then the ephemeral ones.
  defp switcher(siblings, environment) do
    sections =
      siblings
      |> Enum.group_by(& &1.type)
      |> Enum.sort_by(fn {type, _environments} -> type_order(type) end)
      |> Enum.map(fn {type, environments} ->
        {type |> Atom.to_string() |> String.capitalize(),
         for(
           sibling <- environments,
           do: %{id: sibling.name, label: sibling.name, to: ~p"/environments/#{sibling.name}"}
         )}
      end)

    %{
      sections: sections,
      current: environment.name,
      all: {"All environments", ~p"/environments"}
    }
  end

  defp type_order(:production), do: 0
  defp type_order(:ephemeral), do: 1

  # D-133: an environment of no application may hold applications its remover never deployed.
  # What the application's next deployment that needs a database gets once its own resource goes.
  defp unbind_confirmation(binding, nil) do
    "Remove the resource binding of #{binding.application.name}? There is no default resource " <>
      "here, so EHOS refuses its next deployment that needs a database. You can give the " <>
      "application a resource again."
  end

  defp unbind_confirmation(binding, _default) do
    "Remove the resource binding of #{binding.application.name}? Its next deployment uses the " <>
      "default resource. You can give the application a resource again."
  end

  defp data_dropped_confirmation(binding) do
    "Start #{binding.application.name} again without data here? Do this only after the " <>
      "administrator of the database dropped the schema #{binding.schema} on purpose. EHOS " <>
      "then refuses no deployment because the data is gone: the next deployment makes the " <>
      "schema again, empty. You cannot undo this."
  end

  defp whose(%{type: :ephemeral, application_id: nil}),
    do:
      "EHOS withdraws the deployment of each application here and drops its data, " <>
        "also for applications that other people deployed."

  defp whose(_environment), do: ""

  attr :setting, :atom, required: true
  attr :environment, :map, required: true
  attr :default, :map, default: nil
  attr :default_form, :any, required: true
  attr :override_form, :any, required: true
  attr :applications, :list, required: true
  attr :bindable, :list, required: true
  attr :serves, :atom, required: true

  # The environment's default resource, or an application's own, on a form of its own (D-54).
  defp resource_form(assigns) do
    ~H"""
    <.section
      id="resource-setting"
      title={
        if(@setting == :default,
          do: "Default resource of #{@environment.name}",
          else: "Resource of an application in #{@environment.name}"
        )
      }
    >
      <:description>
        The list shows only resources that serve {EhosWeb.ResourcesLive.serves(@serves)}.
        <.link
          id="back-to-environment"
          patch={~p"/environments/#{@environment.name}"}
          class="underline"
        >
          Back to {@environment.name}
        </.link>
      </:description>

      <ResourceComponents.outside_notice
        :if={Enum.any?(@bindable, &ResourceComponents.outside?/1)}
        id="resource-outside-notice"
        resources={Enum.filter(@bindable, &ResourceComponents.outside?/1)}
        class="mb-4"
      />

      <.form
        :if={@setting == :default}
        for={@default_form}
        id="default-resource-form"
        phx-submit="bind_default"
      >
        <.input
          field={@default_form[:resource]}
          type="select"
          label="Resource"
          options={Enum.map(@bindable, &ResourceComponents.option/1)}
          prompt="Choose a resource"
        />
        <.button variant="primary" id="bind-default" phx-disable-with="Setting...">
          Set default resource
        </.button>
      </.form>

      <.form
        :if={@setting == :application}
        for={@override_form}
        id="application-resource-form"
        phx-submit="bind_application"
      >
        <.input
          field={@override_form[:application]}
          type="select"
          label="Application"
          options={Enum.map(@applications, &{&1.name, &1.id})}
        />
        <.input
          field={@override_form[:resource]}
          type="select"
          label="Resource"
          options={Enum.map(@bindable, &ResourceComponents.option/1)}
          prompt="Choose a resource"
        />
        <.button variant="primary" id="bind-application" phx-disable-with="Giving...">
          Give resource
        </.button>
      </.form>
    </.section>
    """
  end

  attr :title, :string, required: true
  attr :about, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true
  slot :form, doc: "how it is changed, under a hairline, for whoever may change it"

  # A part of the environment's resources: what it is, what is bound now, and how it changes.
  defp resource_panel(assigns) do
    ~H"""
    <div class="rounded-lg border border-line-faint bg-surface-1" {@rest}>
      <div class="px-5 pt-4">
        <h3 class="text-[13.5px] font-medium text-fg">{@title}</h3>
        <p class="mt-0.5 text-[13px] text-fg-tertiary">{@about}</p>
      </div>
      <div class="px-5 py-4">{render_slot(@inner_block)}</div>
      <div :for={form <- @form} class="border-t border-line-faint px-5 py-4">
        {render_slot(form)}
      </div>
    </div>
    """
  end

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Environments.get_environment_by_name(name) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "No environment has the name #{name}.")
         |> push_navigate(to: ~p"/environments")}

      environment ->
        environment = preloaded(environment)

        :ok =
          if connected?(socket),
            do: Deployments.subscribe({:environment, environment.id}),
            else: :ok

        {:ok,
         socket
         |> assign(:environment, environment)
         |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
         |> assign(:remove?, Environments.remove?(socket.assigns.current_scope, environment))
         |> assign(:extend?, Environments.extend?(socket.assigns.current_scope, environment))
         |> assign(
           :landscape?,
           Deployments.reads_landscape?(socket.assigns.current_scope, environment)
         )
         |> assign(:max_hours, Ephemeral.settings().max_hours)
         |> assign(:extend_form, extend_form(%{}))
         |> assign(:remove_form, removal_form(%{}))
         |> stream_configure(:deployed, dom_id: &"deployed-#{&1.application.name}")
         |> stream(:deployed, [])
         |> assign(:deployed_count, 0)
         |> assign(:siblings, Environments.list_environments())
         |> assign(:visible, MapSet.new())
         |> assign(:deployable, MapSet.new())
         |> assign(:setting, nil)
         |> assign(:state, :pending)
         |> assign(:manage_resources?, Resources.manage?(socket.assigns.current_scope))
         |> assign(:serves, Resources.serves(environment))
         |> assign(:bindable, bindable(socket.assigns.current_scope, environment))
         |> assign(:applications, applications(socket.assigns.current_scope, environment))
         |> assign(:default_form, resource_form(:default_form, %{}))
         |> assign(:override_form, resource_form(:override_form, %{}))
         |> stream(:overrides, [])
         |> assign(:outside, [])
         |> quota_settings()
         |> quota_loaded(environment)
         |> ask()}
    end
  end

  # `set` opens a resource's form in place of the page, for whoever may bind there, afresh each
  # time. The page's lists are read whenever they are shown: what was streamed to them while the
  # form stood in their place is gone.
  @impl true
  def handle_params(params, _uri, socket) do
    socket = bindings_once(socket)

    %{manage_resources?: manage?, default_used?: used?, applications: applications} =
      socket.assigns

    setting =
      case params["set"] do
        "default" when manage? and not used? -> :default
        "application" when manage? and applications != [] -> :application
        _none -> nil
      end

    socket =
      socket
      |> assign(:setting, setting)
      |> assign(:default_form, resource_form(:default_form, %{}))
      |> assign(:override_form, resource_form(:override_form, %{}))

    cond do
      setting ->
        {:noreply, socket}

      # #688: a form's address, for someone it is not offered to, is the page's.
      is_binary(params["set"]) ->
        {:noreply, to_page_as_read(socket)}

      true ->
        {:noreply, deployed(socket, socket.assigns.environment)}
    end
  end

  # The id of the message on the row, so another message at its sequence is refused; a message
  # parked without an id is named by its sequence alone.
  defp chosen(attrs, id) when is_binary(id) and id != "", do: Map.put(attrs, "parked_id", id)
  defp chosen(attrs, _none), do: attrs

  # A sequence as the page sends it; anything else is handed on to be refused.
  defp sequence(nil), do: nil

  defp sequence(text) when is_binary(text) do
    case Integer.parse(text) do
      {number, ""} -> number
      _other -> text
    end
  end

  defp sequence(other), do: other

  defp parked_done(%{action: :deliver}),
    do:
      "EHOS recorded your request to deliver the message again. When the operator delivers " <>
        "it, the message leaves this list. If the message is still here after 1 hour, and no " <>
        "message of this durable consumer shows \"requested\", ask again."

  defp parked_done(%{action: :drop}),
    do:
      "EHOS recorded your request to drop the message. You cannot undo a drop. When the " <>
        "operator drops it, the message leaves this list. If the message is still here after " <>
        "1 hour and does not show \"requested\", ask again."

  @doc """
  What the page and EHOS's API say when a request about a parked message is refused (D-216).
  """
  @spec parked_refusal(Ehos.Deployments.Parked.refusal()) :: String.t()
  def parked_refusal(:forbidden),
    do:
      "You cannot deliver again or drop this message. This needs ehos.application.deploy on " <>
        "its application in this environment. Ask an administrator for a role binding."

  def parked_refusal(:not_found),
    do:
      "No application here has a durable consumer of that name, or the message that you chose " <>
        "is no longer at that sequence. Read the parked messages of the environment again."

  def parked_refusal(:invalid),
    do:
      "The request is not valid. The action must be deliver or drop, the consumer a name, " <>
        "and the sequence, if given, a whole number from 1."

  def parked_refusal(:not_in_force),
    do:
      "This durable consumer does not take messages in this environment now, so nothing would " <>
        "take the message. Drop it, or deliver it again once its application takes events here."

  def parked_refusal(:too_many_waiting),
    do:
      "100 requests about parked messages wait for the operator in this environment. Ask " <>
        "again in about 30 seconds, after the operator does some of them."

  def parked_refusal(:delivery_waiting),
    do:
      "Another request to deliver again a message of this durable consumer waits, and the " <>
        "status of the environment says why. Ask again after the operator does that request."

  def parked_refusal(:cluster_refused),
    do:
      "EHOS could not read the status of the environment from the cluster. Try again. If it " <>
        "fails again, read the logs of EHOS."

  defp extend_form(params, errors \\ []),
    do: Forms.form(%{hours: :string}, params, as: :extend, errors: errors)

  defp removal_form(params, errors \\ []),
    do: Forms.form(%{confirm: :string}, params, as: :remove, errors: errors)

  # A form's field, or nil for a crafted request that sends something else where the form's is.
  defp field(params, form, name) do
    case params do
      %{^form => %{^name => value}} when is_binary(value) -> value
      _other -> nil
    end
  end

  defp preloaded(environment), do: Environments.with_application_and_template(environment)

  # D-98, #654: an ephemeral environment of an application holds that one alone, so only it is
  # offered a resource there.
  defp applications(scope, %{application_id: owner}) when not is_nil(owner),
    do: Enum.filter(Resources.applications(scope), &(&1.id == owner))

  defp applications(scope, _environment), do: Resources.applications(scope)

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

  # D-65: a deployment there moved, by the poller or a decision.
  # Read while the page is shown; handle_params reads it when a form is left.
  def handle_info({Deployments, :moved, _deployment}, %{assigns: %{setting: nil}} = socket),
    do: {:noreply, deployed(socket, socket.assigns.environment)}

  def handle_info({Deployments, :moved, _deployment}, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:status, result, socket) do
    # One timer: a read asked between two, as after a parked message's request, replaces it.
    _left = if timer = socket.assigns[:refresh], do: Process.cancel_timer(timer)
    socket = assign(socket, :refresh, Process.send_after(self(), :refresh, @refresh_ms))

    state =
      case result do
        {:ok, answer} -> state(answer)
        {:exit, reason} -> state({:error, reason})
      end

    {:noreply, assign(socket, :state, state)}
  end

  @impl true
  # D-216: a parked message delivered again, or dropped, by the operator on its next pass.
  def handle_event("parked", params, socket) do
    attrs =
      %{
        "action" => params["action"],
        "consumer" => params["consumer"],
        "sequence" => sequence(params["sequence"])
      }
      |> chosen(params["parked-id"])

    case Deployments.request_parked(
           socket.assigns.current_scope,
           socket.assigns.environment,
           attrs
         ) do
      {:ok, request} ->
        {:noreply, socket |> put_flash(:info, parked_done(request)) |> ask()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, parked_refusal(reason))}
    end
  end

  # D-100: the name typed is handed to the decision, which refuses any other; a crafted request
  # without it is refused the same way.
  def handle_event("remove", params, socket) do
    environment = socket.assigns.environment
    confirm = field(params, "remove", "confirm")

    case EnvironmentLifecycle.remove(socket.assigns.current_scope, environment, confirm) do
      {:ok, _removed} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "You removed the environment #{environment.name}. The operator now deletes its namespace."
         )
         |> push_navigate(to: ~p"/environments")}

      # The name typed is said wrong under its field, and kept to correct.
      {:error, :confirmation_required} ->
        {:noreply,
         assign(
           socket,
           :remove_form,
           removal_form(params["remove"],
             confirm: EnvironmentsLive.refusal(:confirmation_required)
           )
         )}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, EnvironmentsLive.refusal(reason))}
    end
  end

  # D-98: hours as the form gives them, as seconds; an empty or missing field is the installation's
  # default, and anything but whole hours is handed on to be refused.
  def handle_event("extend", params, socket) do
    seconds = params |> field("extend", "hours") |> Ephemeral.seconds_from_hours()

    case Environments.extend(socket.assigns.current_scope, socket.assigns.environment, seconds) do
      {:ok, extended} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "#{extended.name} now expires at " <>
             Calendar.strftime(extended.expires_at, "%Y-%m-%d %H:%M UTC") <> "."
         )
         |> assign(:environment, preloaded(extended))
         |> assign(:extend_form, extend_form(%{}))}

      # Hours out of range are said under the field, and kept to correct.
      {:error, reason} when reason in [:invalid_expiry, :expiry_too_long] ->
        {:noreply,
         assign(
           socket,
           :extend_form,
           extend_form(params["extend"], hours: EnvironmentsLive.refusal(reason))
         )}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, EnvironmentsLive.refusal(reason))}
    end
  end

  # D-143: a quota's empty fields are the installation's, and limits with no fields filled the
  # installation's; limits the fields cannot show are kept. Ehos.Environments refuses the rest.
  def handle_event("quota", params, socket) do
    # What an earlier save was refused for is not said beside this one's answer; what is typed
    # stays in the fields until a save is accepted (#1226).
    socket = socket |> assign(:quota_form, quota_form()) |> keep_typed(params["resources"])
    environment = socket.assigns.environment
    fields = given(params, "resources", "quota")

    attrs =
      if socket.assigns.limits_fields == :items,
        do: %{"quota" => TemplateResources.quota_given(fields)},
        else: %{
          "quota" => TemplateResources.quota_given(fields),
          "limits" => TemplateResources.given(given(params, "resources", "limits"))
        }

    case EnvironmentLifecycle.set_quota(socket.assigns.current_scope, environment, attrs) do
      {:ok, %{environment: updated, no_longer_fit: names}} ->
        {:noreply,
         socket
         |> put_flash(:info, saved(updated, names))
         |> assign(:environment, preloaded(updated))
         |> assign(:quota_fields, updated.quota || %{})
         |> assign(:limits_fields, TemplateResources.fields(updated.limits))
         |> assign(:no_longer_fit, names)}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, EnvironmentsLive.refusal(:not_found))
         |> push_navigate(to: ~p"/environments")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, quota_refused(socket, changeset)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, EnvironmentsLive.refusal(reason))}
    end
  end

  # A crafted request may lack a field or give one of another type: it then names nothing, and
  # what it does name is handed to Ehos.Resources as the form's would be.
  def handle_event("bind_default", params, socket) do
    environment = socket.assigns.environment
    id = given(params, "default", "resource")

    decide(
      socket,
      {:default_form, params["default"]},
      fn resource ->
        Resources.bind_default(socket.assigns.current_scope, environment, resource)
      end,
      id,
      "The default resource of #{environment.name} is now"
    )
  end

  def handle_event("bind_application", params, socket) do
    environment = socket.assigns.environment
    id = given(params, "override", "resource")

    # Looked up among every application, so a refusal for someone who may not bind is recorded.
    case Resources.get_application(given(params, "override", "application")) do
      nil ->
        {:noreply,
         under_field(
           socket,
           {:override_form, params["override"]},
           :application,
           "That application no longer exists."
         )}

      application ->
        decide(
          socket,
          {:override_form, params["override"]},
          &Resources.bind_application_saying_where(
            socket.assigns.current_scope,
            environment,
            application,
            &1
          ),
          id,
          "The resource of #{application.name} in #{environment.name} is now"
        )
    end
  end

  def handle_event("unbind", params, socket) do
    id = if is_map(params), do: params["id"]

    with %Resources.Binding{environment_id: environment_id} = binding <- Resources.get_binding(id),
         true <- environment_id == socket.assigns.environment.id,
         {:ok, _removed} <- Resources.unbind(socket.assigns.current_scope, binding) do
      {:noreply, socket |> put_flash(:info, removed(binding)) |> load_bindings()}
    else
      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, ResourcesLive.refusal(reason)) |> load_bindings()}

      _gone ->
        {:noreply,
         socket |> put_flash(:error, "That resource binding no longer exists.") |> load_bindings()}
    end
  end

  def handle_event("data_dropped", params, socket) do
    id = if is_map(params), do: params["id"]

    with %Resources.Binding{environment_id: environment_id} = binding <- Resources.get_binding(id),
         true <- environment_id == socket.assigns.environment.id,
         {:ok, forgotten} <- Resources.data_dropped(socket.assigns.current_scope, binding) do
      name = Resources.with_names(forgotten).application.name

      {:noreply,
       socket
       |> put_flash(
         :info,
         "The next deployment of #{name} here makes its schema again, empty."
       )
       |> load_bindings()}
    else
      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, ResourcesLive.refusal(reason)) |> load_bindings()}

      _gone ->
        {:noreply,
         socket |> put_flash(:error, "That resource binding no longer exists.") |> load_bindings()}
    end
  end

  defp removed(%Resources.Binding{application_id: nil}), do: "You removed the default resource."

  defp removed(binding),
    do: "You removed the resource binding of #{Resources.with_names(binding).application.name}."

  # Any registered resource is handed to Ehos.Resources, which refuses one across D-57's line and
  # records the refusal; an id that names none is not a decision.
  defp decide(socket, refused, bind, id, done) do
    case Resources.get_resource(id) do
      nil ->
        {:noreply,
         under_field(
           socket,
           refused,
           :resource,
           "Choose a resource that this environment can use."
         )}

      resource ->
        bound(socket, refused, bind, resource, done)
    end
  end

  defp bound(socket, refused, bind, resource, done) do
    case bind.(resource) do
      {:ok, _binding} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{done} #{resource.name}.")
         |> push_patch(to: ~p"/environments/#{socket.assigns.environment.name}")}

      # The environment removed meanwhile, or the resource: its page is no longer there.
      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, ResourcesLive.refusal(:not_found))
         |> push_navigate(to: ~p"/environments")}

      # The form stays, with the reason under the resource, while it may still change what it
      # sets: not once the capability is gone, nor once the default is used.
      {:error, reason} ->
        socket =
          socket
          |> assign(:manage_resources?, Resources.manage?(socket.assigns.current_scope))
          |> load_bindings()

        {:noreply, refused_resource(socket, refused, ResourcesLive.refusal(reason))}
    end
  end

  defp refused_resource(socket, refused, refusal) do
    if still_settable?(socket),
      do: under_field(socket, refused, :resource, refusal),
      else: socket |> put_flash(:error, refusal) |> to_page_as_read()
  end

  # Under the field of the form the page shows; a crafted event, sent with no form shown, is told
  # in the flash.
  defp under_field(socket, {form, given}, field, refusal) do
    if shown?(socket.assigns.setting, form),
      do: assign(socket, form, resource_form(form, given, [{field, refusal}])),
      else: put_flash(socket, :error, refusal)
  end

  defp shown?(:default, :default_form), do: true
  defp shown?(:application, :override_form), do: true
  defp shown?(_setting, _form), do: false

  defp resource_form(form, given, errors \\ [])

  defp resource_form(:default_form, given, errors),
    do: Forms.form(%{resource: :string}, given, as: :default, errors: errors)

  defp resource_form(:override_form, given, errors),
    do:
      Forms.form(%{application: :string, resource: :string}, given, as: :override, errors: errors)

  defp still_settable?(%{assigns: %{manage_resources?: false}}), do: false
  defp still_settable?(%{assigns: %{setting: :default, default_used?: true}}), do: false
  defp still_settable?(_socket), do: true

  defp given(%{} = params, form, field) do
    case params[form] do
      %{} = fields -> fields[field]
      _missing -> nil
    end
  end

  defp given(_params, _form, _field), do: nil

  # Only someone who is offered the resources has them read.
  defp bindable(scope, environment),
    do: if(Resources.manage?(scope), do: Resources.bindable(environment), else: [])

  # #699: back to the page with the bindings just read, which the patch, in the same message, does
  # not read again. Only for a caller that read them after anything it changed.
  defp to_page_as_read(socket) do
    socket
    |> assign(:bindings_read?, true)
    |> push_patch(to: ~p"/environments/#{socket.assigns.environment.name}")
  end

  defp bindings_once(%{assigns: %{bindings_read?: true}} = socket),
    do: assign(socket, :bindings_read?, false)

  defp bindings_once(socket), do: load_bindings(socket)

  defp load_bindings(socket) do
    {defaults, overrides} =
      socket.assigns.environment
      |> Resources.bindings()
      |> Enum.split_with(&is_nil(&1.application_id))

    default = Enum.find(defaults, &(&1.kind == "postgres"))

    socket
    |> assign(:default, default)
    # D-170: the databases outside the installation bound here, where a data role opens nothing.
    |> assign(
      :outside,
      for(
        %{resource: resource} <- defaults ++ overrides,
        ResourceComponents.outside?(resource),
        uniq: true,
        do: resource
      )
    )
    # A default a deployment used does not move (D-54), so it is neither removed nor replaced.
    |> assign(:default_used?, default != nil and default.used_at != nil)
    |> stream(:overrides, overrides, reset: true)
  end

  defp deployed(socket, environment) do
    deployed = Deployments.deployed(socket.assigns.current_scope, environment)

    socket
    |> assign(:deployed_count, length(deployed))
    |> stream(:deployed, deployed, reset: true)
    # #2107: the events taken here, of the applications the reader may see here.
    |> assign(:visible, MapSet.new(deployed, & &1.application.name))
    # D-216: the applications whose parked messages the reader may deliver again or drop.
    |> assign(
      :deployable,
      for(
        %{application: application} <- deployed,
        Deployments.requests_parked?(socket.assigns.current_scope, application, environment),
        into: MapSet.new(),
        do: application.name
      )
    )
  end

  # D-143: what an environment that is not ephemeral may be given, its own beside the
  # installation's and the ceiling.
  defp quota_settings(socket) do
    settings = Quotas.settings()

    socket
    |> assign(:quota_keys, settings.ceiling |> Map.keys() |> TemplateResources.quota_keys())
    |> assign(:installation_quota, settings.quota)
    |> assign(:ceiling, settings.ceiling)
    |> assign(:installation_limits, TemplateResources.installation_fields(settings.limits))
    |> assign(:quota_form, quota_form())
  end

  # The applications whose next deployment would not fit, for whoever may change the quota: they
  # are the ones to tell when it is lowered. Read once the page is connected, not for its first
  # render as well.
  defp quota_loaded(socket, environment) do
    socket
    |> assign(:quota_fields, environment.quota || %{})
    |> assign(:limits_fields, TemplateResources.fields(environment.limits))
    |> assign(
      :no_longer_fit,
      if(socket.assigns.manage? and environment.type != :ephemeral and connected?(socket),
        do: Deployments.no_longer_fit(environment),
        else: []
      )
    )
  end

  # The quota and limits as typed, for whoever may change them; limits the fields cannot show stay
  # as they are stored.
  defp keep_typed(%{assigns: %{manage?: true}} = socket, %{} = typed) do
    socket
    |> assign(
      :quota_fields,
      TemplateResources.typed_quota(typed["quota"], socket.assigns.quota_keys)
    )
    |> keep_typed_limits(typed["limits"])
  end

  defp keep_typed(socket, _typed), do: socket

  defp keep_typed_limits(%{assigns: %{limits_fields: :items}} = socket, _limits), do: socket

  defp keep_typed_limits(socket, %{} = limits),
    do: assign(socket, :limits_fields, TemplateResources.typed(limits))

  defp keep_typed_limits(socket, _not_sent), do: socket

  defp saved(environment, []), do: "You saved the quota and limits of #{environment.name}."

  defp saved(environment, names),
    do:
      "You saved the quota and limits of #{environment.name}. The next deployment of " <>
        "#{Enum.join(names, ", ")} does not fit. Its pods continue to run."

  @quota_form_types %{quota: :map, limits: :map}

  defp quota_form(errors \\ []),
    do: Forms.form(@quota_form_types, %{}, as: :resources, errors: errors)

  # The quota's or the limits' refusal under its table; a changeset that refuses neither is the
  # environment changed by someone else meanwhile.
  defp quota_refused(socket, %Ecto.Changeset{errors: errors}) do
    case for {field, why} <- errors, field in [:quota, :limits], do: {field, why} do
      [] ->
        put_flash(socket, :error, "The environment changed while you edited it. Try again.")

      refused ->
        errors =
          for {field, why} <- refused,
              do: {field, "Check the #{field}: #{Forms.message(why)}."}

        assign(socket, :quota_form, quota_form(errors))
    end
  end

  # Asks the cluster in a task once the page is connected; the first render shows `:pending`.
  defp ask(socket) do
    if connected?(socket) do
      name = socket.assigns.environment.name
      start_async(socket, :status, fn -> Environments.status(name) end)
    else
      socket
    end
  end
end

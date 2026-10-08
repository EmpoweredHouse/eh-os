defmodule EhosWeb.EnvironmentLive do
  @moduledoc """
  One environment: its type, its namespace, what the operator reported about it, and its removal
  (D-55, D-58).

  Open to whoever holds a platform capability at any scope, as the list is (D-82); the operator's
  message, which can quote the API server, only to those who manage environments. Removing needs
  `ehos.environment.manage` on the whole platform, and is refused while anything names the
  environment. What the operator reported is read as the list reads it, in a task.

  Its resources (D-54): the default resource for a database there, and each application's own,
  with its schema. Binding and removing a binding need `ehos.resource.manage` on the whole
  platform, and only resources serving the environment's class are offered (D-57);
  `Ehos.Resources` checks both again.

  What is deployed there (D-53): each application's deployment in force, for those who may see
  that application's deployments there (`Ehos.Deployments.deployed/2`), so an application's name
  is shown only to whom its page would show it, read again when a deployment there moves (D-65).
  The secrets the platform generated there come later.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  import EhosWeb.EnvironmentComponents

  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Resources
  alias EhosWeb.{EnvironmentsLive, ResourcesLive}

  # How often the operator's report is read again while the page is open.
  @refresh_ms 5_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        {@environment.name}
        <:subtitle>A {@environment.type} environment.</:subtitle>
        <:actions>
          <.button
            :if={@manage?}
            id="remove-environment"
            phx-click="remove"
            data-confirm={"Remove #{@environment.name}? The operator deletes its namespace and everything in it."}
          >
            Remove
          </.button>
        </:actions>
      </.header>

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
        <:item :if={@manage? and is_map(@state) and @state.message} title="The operator says">
          <span id="environment-message">{@state.message}</span>
        </:item>
        <:item title="Created">
          {Calendar.strftime(@environment.inserted_at, "%Y-%m-%d %H:%M UTC")}
        </:item>
      </.list>

      <section id="environment-deployments" class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Deployed here</h2>

        <.table :if={@deployed?} id="deployed" rows={@streams.deployed}>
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

        <p :if={not @deployed?} id="nothing-deployed" class="text-sm">
          Nothing you may see is deployed here.
        </p>
      </section>

      <section id="environment-resources" class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Resources</h2>
        <p class="text-sm text-fg-tertiary">
          What satisfies an application's database here: the environment's default, unless the
          application has its own. Each application gets a schema on it, with an owner role and a
          runtime role.
        </p>

        <.list>
          <:item title="Default for postgres">
            <span :if={@default} id="default-resource" class="font-mono">
              {@default.resource.name}
            </span>
            <span :if={is_nil(@default)} id="default-resource">None: a database is refused here</span>
            <span
              :if={@default && @default.used_at}
              id="default-used"
              class="text-sm text-fg-tertiary"
            >
              Used by a deployment, so it does not move
            </span>
            <.button
              :if={(@manage_resources? and @default) && is_nil(@default.used_at)}
              id="unbind-default"
              phx-click="unbind"
              phx-value-id={@default.id}
              data-confirm="Remove the default? A deployment that needs a database is then refused here."
            >
              Remove
            </.button>
          </:item>
        </.list>

        <.form
          :if={@manage_resources?}
          for={@default_form}
          id="default-resource-form"
          phx-submit="bind_default"
          class="flex items-end gap-2"
        >
          <.input
            field={@default_form[:resource]}
            type="select"
            label={"Default for postgres, among those serving #{EhosWeb.ResourcesLive.serves(@serves)}"}
            options={Enum.map(@bindable, &{&1.name, &1.id})}
            prompt="Choose a resource"
          />
          <.button id="bind-default" phx-disable-with="Binding...">Bind</.button>
        </.form>

        <%!-- An application's name is for those who manage its bindings: the list of applications
        needs ehos.application.register. --%>
        <.table :if={@manage_resources?} id="application-resources" rows={@streams.overrides}>
          <:col :let={{_id, binding}} label="Application">{binding.application.name}</:col>
          <:col :let={{_id, binding}} label="Resource">
            <span class="font-mono">{binding.resource.name}</span>
          </:col>
          <:col :let={{_id, binding}} label="Schema">
            <span class="font-mono">{binding.schema}</span>
          </:col>
          <:col :let={{id, binding}} label="">
            <span :if={binding.used_at} id={"#{id}-used"} class="text-sm text-fg-tertiary">
              Used by a deployment
            </span>
            <.button
              :if={@manage_resources? and is_nil(binding.used_at)}
              id={"#{id}-unbind"}
              phx-click="unbind"
              phx-value-id={binding.id}
              data-confirm={"Remove #{binding.application.name}'s own binding? It then gets the default."}
            >
              Remove
            </.button>
          </:col>
        </.table>

        <p
          :if={@manage_resources? and @override_count == 0}
          id="no-application-resources"
          class="text-sm"
        >
          No application has a resource of its own here.
        </p>

        <.form
          :if={@manage_resources? and @applications != []}
          for={@override_form}
          id="application-resource-form"
          phx-submit="bind_application"
          class="flex items-end gap-2"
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
            label="Its own resource"
            options={Enum.map(@bindable, &{&1.name, &1.id})}
            prompt="Choose a resource"
          />
          <.button id="bind-application" phx-disable-with="Binding...">Bind</.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Environments.get_environment_by_name(name) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "There is no environment #{name}.")
         |> push_navigate(to: ~p"/environments")}

      environment ->
        :ok =
          if connected?(socket),
            do: Deployments.subscribe({:environment, environment.id}),
            else: :ok

        {:ok,
         socket
         |> assign(:environment, environment)
         |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
         |> stream_configure(:deployed, dom_id: &"deployed-#{&1.application.name}")
         |> deployed(environment)
         |> assign(:state, :pending)
         |> assign(:manage_resources?, Resources.manage?(socket.assigns.current_scope))
         |> assign(:serves, Resources.serves(environment))
         |> assign(:bindable, bindable(socket.assigns.current_scope, environment))
         |> assign(:applications, Resources.applications(socket.assigns.current_scope))
         |> assign(:default_form, to_form(%{}, as: :default))
         |> assign(:override_form, to_form(%{}, as: :override))
         |> load_bindings()
         |> ask()}
    end
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

  # D-65: a deployment there moved, by the poller or a decision.
  def handle_info({Deployments, :moved, _deployment}, socket),
    do: {:noreply, deployed(socket, socket.assigns.environment)}

  @impl true
  def handle_async(:status, result, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)

    state =
      case result do
        {:ok, answer} -> state(answer)
        {:exit, reason} -> state({:error, reason})
      end

    {:noreply, assign(socket, :state, state)}
  end

  @impl true
  def handle_event("remove", _params, socket) do
    environment = socket.assigns.environment

    case Environments.remove(socket.assigns.current_scope, environment) do
      {:ok, _removed} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "Removed #{environment.name}. The operator is deleting its namespace."
         )
         |> push_navigate(to: ~p"/environments")}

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
      fn resource ->
        Resources.bind_default(socket.assigns.current_scope, environment, resource)
      end,
      id,
      "#{environment.name}'s default is now"
    )
  end

  def handle_event("bind_application", params, socket) do
    environment = socket.assigns.environment
    id = given(params, "override", "resource")

    # Looked up among every application, so a refusal for someone who may not bind is recorded.
    case Resources.get_application(given(params, "override", "application")) do
      nil ->
        {:noreply, put_flash(socket, :error, "That application no longer exists.")}

      application ->
        decide(
          socket,
          &bind_own(socket.assigns.current_scope, environment, application, &1),
          id,
          "#{application.name}'s own resource here is now"
        )
    end
  end

  def handle_event("unbind", params, socket) do
    id = if is_map(params), do: params["id"]

    with %Resources.Binding{environment_id: environment_id} = binding <- Resources.get_binding(id),
         true <- environment_id == socket.assigns.environment.id,
         {:ok, _removed} <- Resources.unbind(socket.assigns.current_scope, binding) do
      {:noreply, socket |> put_flash(:info, "Removed the binding.") |> load_bindings()}
    else
      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, ResourcesLive.refusal(reason)) |> load_bindings()}

      _gone ->
        {:noreply,
         socket |> put_flash(:error, "That binding no longer exists.") |> load_bindings()}
    end
  end

  defp bind_own(scope, environment, application, resource) do
    case Resources.bind_application(scope, environment, application, resource) do
      # D-63: says where, read again for the application refused.
      {:error, :schema_too_long_elsewhere} ->
        {:error, {:schema_too_long_elsewhere, Resources.too_long_elsewhere(application.name)}}

      result ->
        result
    end
  end

  # Any registered resource is handed to Ehos.Resources, which refuses one across D-57's line and
  # records the refusal; an id that names none is not a decision.
  defp decide(socket, bind, id, done) do
    case Resources.get_resource(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Choose a resource this environment may bind.")}

      resource ->
        case bind.(resource) do
          {:ok, _binding} ->
            {:noreply, socket |> put_flash(:info, "#{done} #{resource.name}.") |> load_bindings()}

          {:error, reason} ->
            {:noreply,
             socket |> put_flash(:error, ResourcesLive.refusal(reason)) |> load_bindings()}
        end
    end
  end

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

  defp load_bindings(socket) do
    {defaults, overrides} =
      socket.assigns.environment
      |> Resources.bindings()
      |> Enum.split_with(&is_nil(&1.application_id))

    socket
    |> assign(:default, Enum.find(defaults, &(&1.kind == "postgres")))
    |> assign(:override_count, length(overrides))
    |> stream(:overrides, overrides, reset: true)
  end

  defp deployed(socket, environment) do
    deployed = Deployments.deployed(socket.assigns.current_scope, environment)

    socket
    |> assign(:deployed?, deployed != [])
    |> stream(:deployed, deployed, reset: true)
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

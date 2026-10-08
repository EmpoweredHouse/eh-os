defmodule EhosWeb.EnvironmentsLive do
  @moduledoc """
  Every environment, with its type and what the operator reported about it, and the form that
  creates one (D-55, D-57, D-58), with its default resource for a database (D-54).

  Whoever holds a platform capability at any scope may see the environments, since their
  bindings, credentials and deployments name them; nobody else does (D-82). Creating one needs
  `ehos.environment.manage` on the whole platform: the form is shown only to its holders, and
  `Ehos.Environments.create/2` checks it again. What the operator reported is read from the
  cluster once the page is connected and every few seconds while it is open, in a task, so a slow
  cluster never holds the page up.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  import EhosWeb.EnvironmentComponents

  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Resources
  alias EhosWeb.ResourcesLive

  # How often the operator's reports are read again while the page is open.
  @refresh_ms 5_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Environments
        <:subtitle>
          Each is a namespace the operator makes and keeps: ehos-env-&lt;name&gt;.
        </:subtitle>
      </.header>

      <p :if={@unknown?} id="cluster-unknown" class="text-sm text-fg-tertiary">
        The cluster could not be asked what the operator reported.
      </p>

      <.table id="environments" rows={@streams.environments}>
        <:col :let={{_id, row}} label="Name">
          <.link navigate={~p"/environments/#{row.environment.name}"}>
            {row.environment.name}
          </.link>
        </:col>
        <:col :let={{_id, row}} label="Type">{row.environment.type}</:col>
        <:col :let={{id, row}} label="State">
          <.status_badge id={"#{id}-state"} state={row.state} />
        </:col>
      </.table>

      <p :if={@count == 0} id="no-environments" class="text-sm">There are no environments yet.</p>

      <section :if={@manage?} class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Create an environment</h2>
        <.form for={@form} id="environment-form" phx-change="validate" phx-submit="create">
          <.input
            field={@form[:name]}
            type="text"
            label={"Name, at most #{Environment.max_name_length()} characters"}
            autocomplete="off"
          />
          <.input
            field={@form[:type]}
            type="select"
            label="Type"
            options={[Production: "production", Ephemeral: "ephemeral"]}
          />
          <.input
            :if={@manage_resources?}
            name="environment[resource]"
            id="environment-resource"
            type="select"
            value={@resource}
            label={"Default resource for a database, among those serving #{EhosWeb.ResourcesLive.serves(@serves)}"}
            options={Enum.map(@bindable, &{&1.name, &1.id})}
            prompt="None yet"
          />
          <.button variant="primary" id="create-environment" phx-disable-with="Creating...">
            Create
          </.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
     |> assign(:manage_resources?, Resources.manage?(socket.assigns.current_scope))
     |> assign(:resource, "")
     |> choosing(:production)
     |> assign(:form, to_form(Environments.change_environment(%{type: "production"})))
     |> assign(:statuses, :pending)
     |> load()
     |> ask()}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

  @impl true
  def handle_async(:statuses, {:ok, statuses}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, socket |> assign(:statuses, statuses) |> load()}
  end

  # The task itself failed: shown as a cluster that could not be asked, and asked again.
  def handle_async(:statuses, {:exit, reason}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, socket |> assign(:statuses, {:error, reason}) |> load()}
  end

  # A new environment shows as being checked until the next refresh reads it: asking at once would
  # start a second refresh loop beside the one already waiting on its timer.
  defp checking(socket, name) do
    case socket.assigns.statuses do
      {:ok, statuses} -> assign(socket, :statuses, {:ok, Map.put(statuses, name, :pending)})
      _pending_or_unknown -> socket
    end
  end

  # Asks the cluster in a task once the page is connected; the first render shows `:pending`.
  defp ask(socket) do
    if connected?(socket),
      do: start_async(socket, :statuses, fn -> Environments.statuses() end),
      else: socket
  end

  @impl true
  def handle_event("validate", %{"environment" => params}, socket) do
    changeset = params |> Environments.change_environment() |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:form, to_form(changeset))
     |> assign(:resource, chosen(params))
     |> choosing(Ecto.Changeset.get_field(changeset, :type) || :production)}
  end

  def handle_event("create", %{"environment" => params}, socket) do
    case Environments.create(socket.assigns.current_scope, params) do
      {:ok, environment} ->
        {:noreply,
         socket
         |> put_flash(:info, created(socket, environment, chosen(params)))
         |> assign(:form, to_form(Environments.change_environment(%{type: "production"})))
         |> assign(:resource, "")
         |> assign(:serves, nil)
         |> choosing(:production)
         |> checking(environment.name)
         |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(Map.put(changeset, :action, :insert)))}

      # D-63: says which schemas, read again for the name refused.
      {:error, :schema_too_long} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           refusal({:schema_too_long, Resources.too_long_in(params["name"])})
         )}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  # The resources an environment of `type` may take as its default (D-57), read again only when
  # the type changes, and only for someone who is offered them.
  defp choosing(socket, type) do
    environment = %Environment{type: type}
    serves = Resources.serves(environment)

    cond do
      socket.assigns[:serves] == serves ->
        socket

      socket.assigns.manage_resources? ->
        assign(socket, serves: serves, bindable: Resources.bindable(environment))

      true ->
        assign(socket, serves: serves, bindable: [])
    end
  end

  # D-54: the default is chosen with the environment, and bound as a decision of its own once the
  # environment exists. A refused binding leaves the environment without one, which its page can
  # bind.
  # The resource the form chose, as text: a crafted request may send anything there.
  defp chosen(%{"resource" => id}) when is_binary(id), do: id
  defp chosen(_params), do: ""

  defp created(socket, environment, id) do
    made = "Created #{environment.name}. The operator is making its namespace."

    case Resources.get_resource(id) do
      nil ->
        made

      resource ->
        case Resources.bind_default(socket.assigns.current_scope, environment, resource) do
          {:ok, _binding} ->
            made <> " Its default resource is #{resource.name}."

          {:error, reason} ->
            made <> " Its default resource was not bound: " <> ResourcesLive.refusal(reason)
        end
    end
  end

  defp load(socket) do
    environments = Environments.list_environments()
    statuses = socket.assigns.statuses

    rows =
      for environment <- environments do
        %{id: environment.id, environment: environment, state: state(statuses, environment.name)}
      end

    socket
    |> assign(:count, length(rows))
    |> assign(:unknown?, match?({:error, _}, statuses))
    |> stream(:environments, rows, reset: true)
  end

  @doc false
  @spec refusal(atom() | {:schema_too_long, [String.t()]}) :: String.t()
  def refusal(:forbidden), do: "Creating and removing environments needs ehos.environment.manage."

  def refusal(:being_removed),
    do: "An environment of that name is still being removed from the cluster. Try again shortly."

  def refusal(:in_use),
    do:
      "Something still names this environment. Remove its role bindings, versions and resource " <>
        "bindings first."

  def refusal(:not_found), do: "That environment no longer exists."

  def refusal(:cluster_refused),
    do: "The cluster refused the change or could not be reached, so nothing was changed."

  def refusal({:schema_too_long, schemas}),
    do:
      "An application with a database has a name too long for an environment of that name" <>
        if(schemas == [],
          do: "",
          else:
            ": #{Resources.listed(schemas)} would be longer than " <>
              "#{Resources.max_schema_length()} characters"
        ) <>
        ". Name it with at most #{Resources.longest_environment_name()} characters."
end

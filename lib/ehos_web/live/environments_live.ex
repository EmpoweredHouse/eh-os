defmodule EhosWeb.EnvironmentsLive do
  @moduledoc """
  Every environment, with its type and what the operator reported about it, and the form that
  creates one (D-55, D-57, D-58).

  Anyone signed in may see the environments, since a binding, a credential and a deployment name
  one. Creating one needs `ehos.environment.manage` on the whole platform: the form is shown only
  to its holders, and `Ehos.Environments.create/2` checks it again. What the operator reported is
  read from the cluster once the page is connected and every few seconds while it is open, in a
  task, so a slow cluster never holds the page up.
  """

  use EhosWeb, :live_view

  import EhosWeb.EnvironmentComponents

  alias Ehos.Environments
  alias Ehos.Environments.Environment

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
    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("create", %{"environment" => params}, socket) do
    case Environments.create(socket.assigns.current_scope, params) do
      {:ok, environment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{environment.name}. The operator is making its namespace.")
         |> assign(:form, to_form(Environments.change_environment(%{type: "production"})))
         |> checking(environment.name)
         |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(Map.put(changeset, :action, :insert)))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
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
  @spec refusal(atom()) :: String.t()
  def refusal(:forbidden), do: "Creating and removing environments needs ehos.environment.manage."

  def refusal(:being_removed),
    do: "An environment of that name is still being removed from the cluster. Try again shortly."

  def refusal(:in_use),
    do: "Something still names this environment. Remove its role bindings and versions first."

  def refusal(:not_found), do: "That environment no longer exists."

  def refusal(:cluster_refused),
    do: "The cluster refused the change or could not be reached, so nothing was changed."
end

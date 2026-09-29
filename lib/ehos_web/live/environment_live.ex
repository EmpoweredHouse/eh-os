defmodule EhosWeb.EnvironmentLive do
  @moduledoc """
  One environment: its type, its namespace, what the operator reported about it, and its removal
  (D-55, D-58).

  Open to anyone signed in, as the list is; the operator's message, which can quote the API
  server, only to those who manage environments. Removing needs `ehos.environment.manage` on the
  whole platform, and is refused while anything names the environment. What the operator reported
  is read as the list reads it, in a task. Steps 5 and 6 of Stage 5 add what
  is deployed there, the resources it binds, and the secrets the platform generated there.
  """

  use EhosWeb, :live_view

  import EhosWeb.EnvironmentComponents

  alias Ehos.Environments
  alias EhosWeb.EnvironmentsLive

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
        {:ok,
         socket
         |> assign(:environment, environment)
         |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
         |> assign(:state, :pending)
         |> ask()}
    end
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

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

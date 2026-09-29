defmodule EhosWeb.EnvironmentLive do
  @moduledoc """
  One environment: its type, its namespace, what the operator reported about it, and its removal
  (D-55, D-58).

  Open to anyone signed in, as the list is. Removing needs `ehos.environment.manage` on the whole
  platform, and is refused while anything names the environment. Steps 5 and 6 of Stage 5 add what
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
        <:item :if={is_map(@state) and @state.message} title="The operator says">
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
        if connected?(socket), do: schedule_refresh()

        {:ok,
         socket
         |> assign(:environment, environment)
         |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
         |> load()}
    end
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()
    {:noreply, load(socket)}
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

  defp load(socket) do
    name = socket.assigns.environment.name

    state =
      case Environments.status(name) do
        {:ok, status} -> status
        {:error, :not_found} -> :absent
        {:error, _reason} -> :unknown
      end

    assign(socket, :state, state)
  end

  defp schedule_refresh do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    :ok
  end
end

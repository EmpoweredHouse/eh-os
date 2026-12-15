defmodule EhosWeb.LogsLive do
  @moduledoc """
  Shows an application's logs in one of its environments (D-93), at
  `/applications/:name/logs?environment=<name>`, for whoever holds `ehos.telemetry.read` within
  the application: they choose among the environments where they hold it. The page is
  `EhosWeb.LogsPage`'s, which reads as the API does.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.telemetry.read", scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.LogsPage, only: [logs: 1]

  alias Ehos.Telemetry
  alias EhosWeb.LogsPage

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]} />
      <.object_tabs tabs={@object.tabs} active="logs" />

      <nav id="log-environments" aria-label="Environment" class="flex flex-wrap gap-2">
        <.link
          :for={environment <- @environments}
          id={"logs-#{environment.name}"}
          patch={~p"/applications/#{@application.name}/logs?#{[environment: environment.name]}"}
          aria-current={@environment && @environment.id == environment.id && "page"}
          class={[
            "rounded-sm border px-2.5 py-1 font-mono text-[12.5px]",
            if(@environment && @environment.id == environment.id,
              do: "border-accent-border text-fg",
              else: "border-line-faint text-fg-secondary hover:text-fg"
            )
          ]}
        >
          {environment.name}
        </.link>
      </nav>

      <p :if={!@environment} id="no-log-environment" class="text-sm text-fg-secondary">
        The logs show the lines that the workloads of {@application.name} wrote in an environment.
        Select an environment above. If no environment shows, you cannot read the logs of {@application.name} in any environment.
        <.docs_link path="architecture/operation/logs-and-telemetry.md">
          Logs and telemetry
        </.docs_link>
      </p>

      <.logs
        :if={@environment}
        form={@form}
        lines={@streams.lines}
        count={@line_count}
        next={@next}
        following={@follower != nil}
        refusal={@refusal}
        deployments={@deployments}
      >
        <:description>
          <span id="logs-explained-page">
            The lines that the workloads of {@application.name} wrote in {@environment.name}, newest first. EHOS keeps the lines for 7 days.
          </span>
          <.docs_link path="architecture/operation/logs-and-telemetry.md">
            Logs and telemetry
          </.docs_link>
        </:description>
      </.logs>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    {:ok,
     socket
     |> assign(:environments, Telemetry.readable_environments(scope, application))
     |> assign(environment: nil, deployments: [])
     |> LogsPage.mount(nil)}
  end

  @impl true
  # Read once the page is connected: the first render, without a socket, would read and record
  # the same reading twice.
  def handle_params(params, _uri, socket) do
    %{application: application, environments: environments} = socket.assigns
    filters = LogsPage.filters(params)

    case {params["environment"], environments} do
      {nil, [first | _]} ->
        {:noreply, push_patch(socket, to: logs_path(application, first, filters))}

      {name, _environments} ->
        {:noreply, shown(socket, Enum.find(environments, &(&1.name == name)), filters)}
    end
  end

  defp shown(socket, nil, _filters), do: close(socket)
  defp shown(socket, environment, filters), do: open(socket, environment, filters)

  defp close(socket) do
    socket
    |> LogsPage.stop_following()
    |> assign(environment: nil, target: nil)
    |> LogsPage.clear()
  end

  defp open(socket, environment, filters) do
    %{current_scope: scope, application: application} = socket.assigns

    socket = assign(socket, :environment, environment)

    if connected?(socket) do
      socket
      |> assign(:deployments, Telemetry.deployments(scope, application, environment))
      |> LogsPage.read({application.name, environment.name}, filters)
    else
      socket
    end
  end

  defp logs_path(application, environment, filters) do
    query = filters |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
    ~p"/applications/#{application.name}/logs?#{Map.put(query, "environment", environment.name)}"
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    %{application: application, environment: environment} = socket.assigns

    {:noreply,
     push_patch(socket, to: logs_path(application, environment, LogsPage.filters(filters)))}
  end

  def handle_event("older", _params, socket), do: {:noreply, LogsPage.older(socket)}
  def handle_event("follow", _params, socket), do: {:noreply, LogsPage.follow(socket)}
  def handle_event("stop", _params, socket), do: {:noreply, LogsPage.stop_following(socket)}

  @impl true
  def handle_info({Telemetry, follower, message}, socket),
    do: {:noreply, LogsPage.handle_tail(socket, follower, message)}

  def handle_info({:DOWN, _ref, :process, pid, _reason}, socket),
    do: {:noreply, LogsPage.handle_down(socket, pid)}
end

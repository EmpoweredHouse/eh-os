defmodule EhosWeb.PlatformLogsLive do
  @moduledoc """
  The installation's tab Logs (D-223), at `/installation/logs`. It shows EHOS's own logs (D-93,
  D-102): its governance plane's, its operator's and the rest of `ehos-system`'s, for whoever holds
  `ehos.platform_telemetry.read` at the whole platform. The security logs are a page beside it
  (`EhosWeb.SecurityLogsLive`). The page is `EhosWeb.LogsPage`'s, which
  reads as the API does.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.platform_telemetry.read", scope: :platform

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.InstallationComponents
  import EhosWeb.LogsPage, only: [logs: 1, logs_source: 1]

  alias Ehos.Telemetry
  alias EhosWeb.LogsPage

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="logs" />
      <.logs_source :if={@both_sources} active={:platform} />

      <.logs
        form={@form}
        lines={@streams.lines}
        count={@line_count}
        next={@next}
        following={@follower != nil}
        refusal={@refusal}
      >
        <:description>
          <span id="platform-logs-explained">
            The lines that the governance plane, the operator and the other parts of EHOS wrote,
            newest first. To read the logs of an application, open the tab Logs of the application.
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
  # The link to the other source only where this person reads both.
  def mount(_params, _session, socket) do
    socket = LogsPage.mount(socket, :platform)

    {:ok,
     assign(socket, :both_sources, Telemetry.security_readable?(socket.assigns.current_scope))}
  end

  @impl true
  # Read once the page is connected, so a reading is read and recorded once.
  def handle_params(params, _uri, socket) do
    if connected?(socket),
      do: {:noreply, LogsPage.read(socket, :platform, LogsPage.filters(params))},
      else: {:noreply, socket}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    query =
      filters |> LogsPage.filters() |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    {:noreply, push_patch(socket, to: ~p"/installation/logs?#{query}")}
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

defmodule EhosWeb.SecurityLogsLive do
  @moduledoc """
  The security logs (D-244), at `/installation/logs/security`, under the installation's tab Logs:
  the ingress controller's access log, one line for each request with the client's address, the
  lines of the cluster's own components, the server's own for SSH, sudo and k3s (D-245), and the
  API server's audit log (D-264), for whoever holds `ehos.security_telemetry.read` at the whole
  platform. The page is `EhosWeb.LogsPage`'s, which reads as the API does.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.security_telemetry.read", scope: :platform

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
      <.logs_source :if={@both_sources} active={:security} />

      <.logs
        form={@form}
        lines={@streams.lines}
        count={@line_count}
        next={@next}
        following={@follower != nil}
        refusal={@refusal}
        origin="Pod or node"
      >
        <:description>
          <span id="security-logs-explained">
            One line for each request that the ingress controller sent to an application, with
            the address of the client, and the lines of the components of the cluster. The server's
            own lines for SSH, sudo and k3s are here too. The audit log of the cluster shows who
            changed what in Kubernetes. The newest line is first.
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
    socket = LogsPage.mount(socket, :security)

    {:ok,
     assign(socket, :both_sources, Telemetry.platform_readable?(socket.assigns.current_scope))}
  end

  @impl true
  # Read once the page is connected, so a reading is read and recorded once.
  def handle_params(params, _uri, socket) do
    if connected?(socket),
      do: {:noreply, LogsPage.read(socket, :security, LogsPage.filters(params))},
      else: {:noreply, socket}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    query =
      filters |> LogsPage.filters() |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    {:noreply, push_patch(socket, to: ~p"/installation/logs/security?#{query}")}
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

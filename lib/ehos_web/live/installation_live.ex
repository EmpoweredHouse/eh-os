defmodule EhosWeb.InstallationLive do
  @moduledoc """
  Where the installation runs and what it uses (D-87, D-90; Stage 7, step 11, #349): what the
  installer said it is, each node's capacity and use, and each environment's and application's use
  against its quota. `ehosctl installation` reads the same, from the same function,
  `Ehos.Installation.read/1`.

  Whoever holds a platform capability at any scope may see it, as the environments (D-82). The
  cluster is read once the page is connected and every 15 seconds while it is open, about as often
  as metrics-server reads the nodes, in a task, so a slow cluster never holds the page up.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Installation

  # How often the cluster is read again while the page is open.
  @refresh_ms 15_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Installation
        <:subtitle>Where EHOS runs, and what it and its applications use now.</:subtitle>
      </.header>

      <.list>
        <:item title="Name">{@description.name || "not said"}</:item>
        <:item title="Provider">{@description.provider || "not said"}</:item>
        <:item title="Region">{@description.region || "not said"}</:item>
        <:item title="Size">{@description.size || "not said"}</:item>
        <:item title="Console">
          <span id="installation-console" class="font-mono">{@description.console}</span>
        </:item>
      </.list>

      <p :if={@reading == :pending} id="installation-pending" class="text-sm text-fg-tertiary">
        Reading the cluster.
      </p>

      <.notice :if={@cluster == :unavailable} id="cluster-unavailable" kind={:error}>
        The cluster could not be asked about its nodes and quotas, so they are not shown.
      </.notice>

      <.notice :if={@usage == :unavailable} id="usage-unavailable">
        The cluster's metrics API did not answer, so what is used now is not shown. A cluster
        without metrics-server has none.
      </.notice>

      <section class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Nodes</h2>
        <.table id="nodes" rows={@streams.nodes}>
          <:col :let={{_id, node}} label="Node"><span class="font-mono">{node.name}</span></:col>
          <:col :let={{id, node}} label="CPU used">
            <span id={"#{id}-cpu"}>{used(node.used, :cpu_millicores, node.allocatable)}</span>
          </:col>
          <:col :let={{id, node}} label="Memory used">
            <span id={"#{id}-memory"}>{used(node.used, :memory_bytes, node.allocatable)}</span>
          </:col>
          <:col :let={{_id, node}} label="Capacity">
            {cpu(node.capacity.cpu_millicores)}, {memory(node.capacity.memory_bytes)}
          </:col>
        </.table>
      </section>

      <section class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Environments</h2>
        <p class="text-sm text-fg-tertiary">
          The quota limits what an environment's pods request; a pod may use more than it requested,
          up to its limit.
        </p>
        <.table id="installation-environments" rows={@streams.environments}>
          <:col :let={{_id, environment}} label="Environment">
            <.link navigate={~p"/environments/#{environment.name}"}>{environment.name}</.link>
          </:col>
          <:col :let={{id, environment}} label="CPU used">
            <span id={"#{id}-cpu"}>{measured(environment.used, :cpu_millicores)}</span>
          </:col>
          <:col :let={{id, environment}} label="Memory used">
            <span id={"#{id}-memory"}>{measured(environment.used, :memory_bytes)}</span>
          </:col>
          <:col :let={{id, environment}} label="CPU requested">
            <span id={"#{id}-cpu-quota"}>{against(environment, :cpu_requests_millicores)}</span>
          </:col>
          <:col :let={{id, environment}} label="Memory requested">
            <span id={"#{id}-memory-quota"}>{against(environment, :memory_requests_bytes)}</span>
          </:col>
          <:col :let={{_id, environment}} label="Pods">{against(environment, :pods)}</:col>
        </.table>
      </section>

      <section class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Applications</h2>
        <.table id="installation-applications" rows={@streams.applications}>
          <:col :let={{_id, row}} label="Application">{row.application}</:col>
          <:col :let={{_id, row}} label="Environment">{row.environment}</:col>
          <:col :let={{_id, row}} label="Pods">{row.pods}</:col>
          <:col :let={{id, row}} label="CPU used">
            <span id={"#{id}-cpu"}>{cpu(row.used.cpu_millicores)}</span>
          </:col>
          <:col :let={{_id, row}} label="Memory used">{memory(row.used.memory_bytes)}</:col>
        </.table>
        <p :if={@applications == 0} id="no-applications" class="text-sm text-fg-tertiary">
          No application's pods are running, or their use is not known.
        </p>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:description, Installation.description())
     |> stream_configure(:nodes, dom_id: &"node-#{dom(&1.name)}")
     |> stream_configure(:environments, dom_id: &"environment-#{&1.name}")
     |> stream_configure(:applications,
       # `_` is in neither name, so no two pairs make one id.
       dom_id: &"application-#{&1.environment}_#{&1.application}"
     )
     |> present(:pending)
     |> ask()}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

  @impl true
  def handle_async(:reading, {:ok, {:ok, reading}}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, present(socket, reading)}
  end

  # The person lost their platform capability while the page was open: it stops reading.
  def handle_async(:reading, {:ok, {:error, :forbidden}}, socket) do
    {:noreply,
     socket
     |> present(:pending)
     |> assign(:reading, :refused)
     |> put_flash(:error, "Reading the installation needs a platform capability, now gone.")}
  end

  # The task itself failed: shown as a cluster that could not be asked, and asked again.
  def handle_async(:reading, {:exit, _reason}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, socket |> present(:pending) |> assign(:cluster, :unavailable)}
  end

  # Asks the cluster in a task once the page is connected; the first render waits for nothing.
  defp ask(socket) do
    if connected?(socket) do
      scope = socket.assigns.current_scope
      start_async(socket, :reading, fn -> Installation.read(scope) end)
    else
      socket
    end
  end

  defp present(socket, :pending) do
    socket
    |> assign(reading: :pending, cluster: :available, usage: :available, applications: 0)
    |> stream(:nodes, [], reset: true)
    |> stream(:environments, [], reset: true)
    |> stream(:applications, [], reset: true)
  end

  defp present(socket, reading) do
    applications =
      for environment <- reading.environments, application <- environment.applications do
        Map.merge(application, %{application: application.name, environment: environment.name})
      end

    socket
    |> assign(
      reading: :read,
      description: reading.description,
      cluster: reading.cluster,
      usage: reading.usage,
      applications: length(applications)
    )
    |> stream(:nodes, reading.nodes, reset: true)
    |> stream(:environments, reading.environments, reset: true)
    |> stream(:applications, applications, reset: true)
  end

  # A node's name is a DNS name, whose dots would make its id awkward to select.
  defp dom(name), do: String.replace(name, ".", "-")

  defp used(nil, _key, _of), do: "not known"

  defp used(used, key, of),
    do: "#{format(key, Map.fetch!(used, key))} of #{format(key, Map.fetch!(of, key))}"

  defp measured(nil, _key), do: "not known"
  defp measured(used, key), do: format(key, Map.fetch!(used, key))

  defp against(%{quota: nil}, _key), do: "no quota yet"

  defp against(%{quota: quota, requested: requested}, key) do
    case {Map.get(requested || %{}, key), Map.get(quota, key)} do
      {_requested, nil} -> "no limit"
      {nil, limit} -> "? of #{format(key, limit)}"
      {asked, limit} -> "#{format(key, asked)} of #{format(key, limit)}"
    end
  end

  defp format(key, amount) when key in [:cpu_millicores, :cpu_requests_millicores],
    do: cpu(amount)

  defp format(key, amount) when key in [:memory_bytes, :memory_requests_bytes], do: memory(amount)
  defp format(:pods, amount), do: Integer.to_string(amount)

  @doc false
  # Whole CPUs from 1, as Kubernetes writes a quota, and millicores below, as it writes a request.
  @spec cpu(integer()) :: String.t()
  def cpu(millicores) when millicores >= 1000 and rem(millicores, 1000) == 0,
    do: "#{div(millicores, 1000)} CPU"

  def cpu(millicores) when millicores >= 1000,
    do: "#{:erlang.float_to_binary(millicores / 1000, decimals: 2)} CPU"

  def cpu(millicores), do: "#{millicores}m CPU"

  @doc false
  # Binary units, as a quota is written: 4 GiB, 512 MiB.
  @spec memory(integer()) :: String.t()
  def memory(bytes) when bytes >= 1024 * 1024 * 1024,
    do: "#{rounded(bytes / (1024 * 1024 * 1024))} GiB"

  def memory(bytes), do: "#{rounded(bytes / (1024 * 1024))} MiB"

  defp rounded(amount) do
    if amount == Float.round(amount),
      do: amount |> trunc() |> Integer.to_string(),
      else: :erlang.float_to_binary(amount, decimals: 1)
  end
end

defmodule EhosWeb.InstallationLive do
  @moduledoc """
  The installation's tabs Overview and Mail (D-223), at `/installation` and
  `/installation?tab=mail`. The overview shows where the installation runs and what it uses
  (D-87, D-90): what the
  installer said it is, which EHOS runs, from which commit and since when it is installed, each
  node's capacity and use, and each environment's and application's use
  against its quota. `ehosctl status` reads the same, from the same function,
  `Ehos.Installation.read/1`.

  Someone who holds `ehos.mail.manage` also sees the applications that ask to send mail, and
  agrees how far each may, per environment, or withdraws it.

  Whoever holds a platform capability at any scope may see it, as the environments. The
  cluster is read once the page is connected and every 15 seconds while it is open, about as often
  as metrics-server reads the nodes, in a task, so a slow cluster never holds the page up.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Applications.EhosYaml.Mail
  alias Ehos.Installation
  alias Ehos.Mail.Agreements, as: MailAgreements

  # How often the cluster is read again while the page is open.
  @refresh_ms 15_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active={@tab} tabs={@tabs} />

      <%!-- The overview stays drawn under Mail: its lists are streams, which the server does not
      keep, so a list taken out of the page would come back empty until the next reading. --%>
      <div id="installation-overview" class={["space-y-4", @tab != "overview" && "hidden"]}>
        <.overview {assigns} />
      </div>
      <.mail_requests :if={@tab == "mail" and @mail_requests != nil} requests={@mail_requests} />
    </Layouts.app>
    """
  end

  defp overview(assigns) do
    ~H"""
    <p id="installation-summary" class="text-sm text-fg-secondary">
      Installation · EHOS <span id="installation-version" class="font-mono">{@ehos.version}</span>
      · <span id="installation-console" class="font-mono">{@description.console}</span>.
      An installation is one EHOS for one company. It serves no other company.
      <.docs_link path="architecture/platform/installation-and-upgrade.md">
        Installation and upgrade
      </.docs_link>
    </p>

    <div id="installation-panels" class="grid gap-3 sm:grid-cols-3">
      <div class="rounded-lg border border-line-faint bg-surface-1 px-4 py-3">
        <p class="text-[12.5px] text-fg-tertiary">Nodes</p>
        <p id="installation-node-count" class="text-base font-medium text-fg">
          {node_count(@reading, @nodes, @node_count)}
        </p>
      </div>
      <%!-- #749: set by the chart (D-128), recorded in the audit record when it changes. --%>
      <div class="rounded-lg border border-line-faint bg-surface-1 px-4 py-3">
        <p class="text-[12.5px] text-fg-tertiary">Four eyes on promotions</p>
        <p
          id="installation-four-eyes"
          data-four-eyes={to_string(@four_eyes.on)}
          class="text-base font-medium text-fg"
        >
          {if @four_eyes.on, do: "On", else: "Off"}
        </p>
        <p :if={@four_eyes.since} class="text-[12.5px] text-fg-tertiary">
          Since
          <time datetime={DateTime.to_iso8601(@four_eyes.since)}>
            {Calendar.strftime(@four_eyes.since, "%Y-%m-%d %H:%M UTC")}
          </time>
        </p>
      </div>
      <%!-- D-158, D-162 (#1282): the company's DNS records, on the tab Domains. --%>
      <div class="rounded-lg border border-line-faint bg-surface-1 px-4 py-3">
        <p class="text-[12.5px] text-fg-tertiary">Where it runs</p>
        <p class="text-base font-medium text-fg">{@description.provider || "Not set"}</p>
        <p class="text-[12.5px] text-fg-tertiary">{@description.region || "No region set"}</p>
      </div>
    </div>

    <p :if={@reading == :pending} id="installation-pending" class="text-sm text-fg-tertiary">
      EHOS asks the cluster for its state.
    </p>

    <.notice :if={@stale?} id="reading-stale" kind={:error}>
      EHOS cannot read the cluster now. The page shows the last values that EHOS read. EHOS
      tries again in 15 seconds.
    </.notice>

    <.notice :if={@reading == :failed} id="cluster-unavailable" kind={:error}>
      EHOS cannot read the cluster. EHOS tries again in 15 seconds.
    </.notice>

    <.notice :if={@quotas == :unavailable} id="quotas-unavailable" kind={:error}>
      EHOS cannot list the quotas of the environments, so the page does not show them.
    </.notice>

    <.notice :if={@usage == :unavailable} id="usage-unavailable">
      The metrics API of the cluster did not answer, so the page does not show the current use.
      A cluster without metrics-server has no metrics API.
    </.notice>

    <.table_card id="node-use" title="Nodes" count={shown(@reading, @node_count)}>
      <:description>
        The machines of the cluster that EHOS runs on. For each machine, the table shows the CPU
        and memory that it uses now, what it can give to pods, and its total capacity.
      </:description>
      <:notice :if={@nodes == :unavailable}>
        <span id="nodes-unavailable">
          EHOS cannot list the nodes of the cluster, so the page does not show them.
        </span>
      </:notice>
      <:empty>{unread(@reading) || nodes_empty(@nodes)}</:empty>
      <.table id="nodes" rows={@streams.nodes} loading={@reading == :pending}>
        <:col :let={{_id, node}} label="Node"><span class="font-mono">{node.name}</span></:col>
        <:col :let={{id, node}} label="CPU used">
          <span id={"#{id}_cpu"}>{used(node.used, :cpu_millicores, node.allocatable)}</span>
        </:col>
        <:col :let={{id, node}} label="Memory used">
          <span id={"#{id}_memory"}>{used(node.used, :memory_bytes, node.allocatable)}</span>
        </:col>
        <:col :let={{_id, node}} label="Capacity">
          {cpu(node.capacity.cpu_millicores)}, {memory(node.capacity.memory_bytes)}
        </:col>
      </.table>
    </.table_card>

    <.table_card
      id="environment-use"
      title="Use by environment"
      count={shown(@reading, @environment_count)}
    >
      <:description>
        The CPU and memory that the pods of each environment use now, and what they request
        against the quota. The quota limits what the pods of an environment request. A pod can
        use more than it requested, up to its limit.
      </:description>
      <:empty>
        {unread(@reading) ||
          "No environments. An environment shows here when a person or a pipeline creates it."}
      </:empty>
      <:foot>EHOS reads the cluster again every 15 seconds while this page is open.</:foot>
      <.table
        id="installation-environments"
        rows={@streams.environments}
        loading={@reading == :pending}
        row_link={fn {_id, environment} -> {:navigate, ~p"/environments/#{environment.name}"} end}
        row_label={fn {_id, environment} -> environment.name end}
      >
        <:col :let={{_id, environment}} label="Environment">
          <span class="text-fg">{environment.name}</span>
        </:col>
        <:col :let={{id, environment}} label="CPU used">
          <span id={"#{id}_cpu"}>{measured(environment.used, :cpu_millicores)}</span>
        </:col>
        <:col :let={{id, environment}} label="Memory used">
          <span id={"#{id}_memory"}>{measured(environment.used, :memory_bytes)}</span>
        </:col>
        <:col :let={{id, environment}} label="CPU requested">
          <span id={"#{id}_cpu_quota"}>
            {against(environment, :cpu_requests_millicores, @quotas)}
          </span>
        </:col>
        <:col :let={{id, environment}} label="Memory requested">
          <span id={"#{id}_memory_quota"}>
            {against(environment, :memory_requests_bytes, @quotas)}
          </span>
        </:col>
        <:col :let={{_id, environment}} label="Pods">{against(environment, :pods, @quotas)}</:col>
      </.table>
    </.table_card>

    <.table_card
      id="application-use"
      title="Use by application"
      count={shown(@reading, @application_count)}
    >
      <:description>
        What each application runs in each environment now. The table shows the number of its
        pods that report their use, and the CPU and memory that they use together.
      </:description>
      <:empty>
        <span id="no-applications">
          {unread(@reading) || "No pods of applications run, or EHOS does not know their use."}
        </span>
      </:empty>
      <.table
        id="installation-applications"
        rows={@streams.applications}
        loading={@reading == :pending}
      >
        <:col :let={{_id, row}} label="Application">{row.application}</:col>
        <:col :let={{_id, row}} label="Environment">{row.environment}</:col>
        <:col :let={{_id, row}} label="Pods">{row.pods}</:col>
        <:col :let={{id, row}} label="CPU used">
          <span id={"#{id}_cpu"}>{cpu(row.used.cpu_millicores)}</span>
        </:col>
        <:col :let={{_id, row}} label="Memory used">{memory(row.used.memory_bytes)}</:col>
      </.table>
    </.table_card>

    <.list>
      <:item title="Name">{@description.name || "Not set"}</:item>
      <:item title="Provider">{@description.provider || "Not set"}</:item>
      <:item title="Region">{@description.region || "Not set"}</:item>
      <:item title="Size">{@description.size || "Not set"}</:item>
      <:item title="Commit">
        <span id="installation-commit" class={@ehos.commit && "font-mono"} title={@ehos.commit}>
          <%= cond do %>
            <% url = EhosWeb.Docs.commit_url(@ehos.commit) -> %>
              <.link href={url}>{String.slice(@ehos.commit, 0, 12)}</.link>
            <% @ehos.commit -> %>
              {@ehos.commit}
            <% true -> %>
              Not set
          <% end %>
        </span>
      </:item>
      <:item title="Installed">
        <%= if @ehos.installed_at do %>
          <time
            id="installation-installed-at"
            datetime={DateTime.to_iso8601(@ehos.installed_at)}
            title={DateTime.to_iso8601(@ehos.installed_at)}
          >
            {Calendar.strftime(@ehos.installed_at, "%Y-%m-%d %H:%M UTC")}
          </time>
        <% else %>
          <span id="installation-installed-at">Not recorded</span>
        <% end %>
      </:item>
    </.list>
    """
  end

  attr :requests, :list, required: true

  # D-140: an agreement is given only to what an application asks, and listed until it is
  # withdrawn. Agreeing to some of its reply domains only is done through EHOS's API.
  defp mail_requests(assigns) do
    ~H"""
    <.table_card id="mail-requests" title="Applications sending mail" count={length(@requests)}>
      <:description>
        These applications ask to send mail through EHOS. Each row is one application in one
        environment. An application asks to send to the people of the company only, or to any
        address. Through EHOS, it sends only as far as its mail agreement allows, and only while
        its deployment still asks.
      </:description>
      <:empty>
        No application asks to send mail. A row shows here when a deployment asks to send mail
        through EHOS.
      </:empty>
      <.table id="mail" rows={@requests} row_id={&"mail-#{key(&1)}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application.name}</span>
        </:col>
        <:col :let={request} label="Environment">{request.environment.name}</:col>
        <:col :let={request} label="Asks">
          {if request.asks, do: asked(request.asks), else: "No longer asks"}
        </:col>
        <:col :let={request} label="Agreement">
          <%= if request.agreement do %>
            <.badge kind={:accent}>{request.agreement.level}</.badge>
            <span class="mt-1 block text-fg-tertiary">
              {agreed(request.agreement)}{if request.by, do: ", by #{request.by}"}
            </span>
          <% else %>
            <.badge kind={:neutral}>No mail agreement</.badge>
          <% end %>
        </:col>
        <:col :let={request} label="">
          <div class="flex flex-wrap gap-2">
            <.button
              :if={request.asks}
              id={"mail-agree-#{key(request)}"}
              phx-click="mail_agree"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
              phx-value-level={request.asks.level}
            >
              Agree to request
            </.button>
            <.button
              :if={request.asks && request.asks.level == :external}
              id={"mail-agree-internal-#{key(request)}"}
              phx-click="mail_agree"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
              phx-value-level="internal"
            >
              Agree to people only
            </.button>
            <.button
              :if={request.agreement}
              id={"mail-withdraw-#{key(request)}"}
              phx-click="mail_withdraw"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
            >
              Withdraw mail agreement
            </.button>
          </div>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # While the cluster is read, the tables show their placeholder rows.
  defp shown(:pending, _count), do: 1
  defp shown(_reading, count), do: count

  defp node_count(:read, :available, count), do: Integer.to_string(count)
  defp node_count(_reading, _nodes, _count), do: "Not known"

  # By ids: names joined with a hyphen can be the same for two pairs.
  defp key(request), do: "#{request.application.id}-#{request.environment.id}"

  defp asked(asks), do: String.capitalize(Mail.asked(struct!(Mail, asks)))

  defp agreed(%{level: level, reply_domains: domains}),
    do: Mail.asked(%Mail{level: level, reply_domains: domains})

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:description, Installation.description())
     |> assign(:ehos, Installation.ehos())
     |> assign(:four_eyes, Installation.four_eyes())
     |> assign(:tabs, tabs(socket.assigns.object.tabs))
     # `_` is in no name of a node, an environment or an application, so it parts a row's id from
     # the names in it and from its cells' ids: no two rows or cells share one.
     |> stream_configure(:nodes, dom_id: &"node_#{&1.name}")
     |> stream_configure(:environments, dom_id: &"environment_#{&1.name}")
     |> stream_configure(:applications,
       dom_id: &"application_#{&1.environment}_#{&1.application}"
     )
     |> present(:pending)
     |> assign_mail()
     |> ask()}
  end

  # Overview and Mail are this page's: moving between them patches it.
  defp tabs(tabs) do
    for tab <- tabs, do: Map.put(tab, :patch, tab.id in ["overview", "mail"])
  end

  # Mail shows only to whoever is shown the requests; anyone else, and any other tab asked, sees
  # the overview.
  @impl true
  def handle_params(params, _uri, socket) do
    tab =
      if params["tab"] == "mail" and socket.assigns.mail_requests != nil,
        do: "mail",
        else: "overview"

    {:noreply, assign(socket, :tab, tab)}
  end

  # Only someone who holds ehos.mail.manage at the platform is shown the requests; agreeing asks
  # again.
  defp assign_mail(socket) do
    case MailAgreements.requests(socket.assigns.current_scope) do
      {:ok, requests} -> assign(socket, :mail_requests, requests)
      {:error, :forbidden} -> assign(socket, :mail_requests, nil)
    end
  end

  # D-140: agreeing as asked takes the level shown and every reply domain asked; to people only,
  # the domains too. What the deployment that sends asks is read again, so a request that changed
  # since the page was drawn is decided against what it asks now.
  @impl true
  def handle_event(
        "mail_agree",
        %{"application" => application, "environment" => environment} = params,
        socket
      ) do
    scope = socket.assigns.current_scope

    {:ok, requests} =
      with {:error, :forbidden} <- MailAgreements.requests(scope), do: {:ok, []}

    domains =
      Enum.find_value(requests, [], fn request ->
        (request.application.id == application and request.environment.id == environment and
           request.asks) && request.asks.reply_domains
      end)

    decided(
      socket,
      MailAgreements.agree(scope, application, environment, %{
        level: params["level"],
        reply_domains: domains
      }),
      "You gave the mail agreement."
    )
  end

  def handle_event(
        "mail_withdraw",
        %{"application" => application, "environment" => environment},
        socket
      ) do
    result = MailAgreements.withdraw(socket.assigns.current_scope, application, environment)

    decided(
      socket,
      result,
      "You withdrew the mail agreement. EHOS refuses the next message of the application."
    )
  end

  # D-39: an event without its ids, as a crafted one can be, changes nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # Someone who no longer holds ehos.mail.manage is shown the overview.
  defp decided(socket, result, done) do
    socket = assign_mail(socket)
    socket = if socket.assigns.mail_requests, do: socket, else: assign(socket, :tab, "overview")

    case result do
      {:ok, _agreement} -> {:noreply, put_flash(socket, :info, done)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, mail_refusal(reason))}
    end
  end

  @doc """
  What the Installation page says of a refused mail agreement, its change or its withdrawal
  (D-140), which EHOS's API says too (`EhosWeb.AgreementController`).
  """
  @spec mail_refusal(atom()) :: String.t()
  def mail_refusal(:forbidden),
    do:
      "You cannot agree how far an application can send mail. " <>
        "Ask a person who manages role bindings for a role that grants ehos.mail.manage."

  def mail_refusal(:not_found),
    do: "That application, environment or agreement no longer exists."

  def mail_refusal(:not_requested),
    do: "That application no longer asks to send mail there."

  def mail_refusal(:wider_than_asked),
    do:
      "What that application asks now is to write to the people of the company only. " <>
        "EHOS gives a wider agreement after its request asks for any address."

  def mail_refusal(:domain_not_asked),
    do: "That application does not name all of those reply domains there."

  def mail_refusal(:invalid),
    do: "A mail agreement names a level, internal or external, and at most 8 reply domains."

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
     |> assign(:mail_requests, nil)
     |> assign(:tab, "overview")
     |> put_flash(
       :error,
       "You no longer hold a platform capability. The page no longer shows the installation."
     )}
  end

  # The task itself failed, as on a database that did not answer: the last reading stays, said to
  # be the last, and it is asked again. With none yet, the page says the cluster could not be read.
  # A reading that comes back is shown as it is, what it could not read included, as the API
  # shows it.
  def handle_async(:reading, {:exit, _reason}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)

    case socket.assigns.reading do
      :read -> {:noreply, assign(socket, :stale?, true)}
      _none -> {:noreply, assign(socket, :reading, :failed)}
    end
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
    |> assign(
      reading: :pending,
      stale?: false,
      nodes: :available,
      quotas: :available,
      usage: :available,
      node_count: 0,
      environment_count: 0,
      application_count: 0
    )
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
      stale?: false,
      description: reading.description,
      ehos: reading.ehos,
      four_eyes: reading.four_eyes,
      nodes: if(reading.nodes, do: :available, else: :unavailable),
      quotas: reading.quotas,
      usage: reading.usage,
      node_count: length(reading.nodes || []),
      environment_count: length(reading.environments),
      application_count: length(applications)
    )
    |> stream(:nodes, reading.nodes || [], reset: true)
    |> stream(:environments, reading.environments, reset: true)
    |> stream(:applications, applications, reset: true)
  end

  # What an empty table says when the cluster was not read: not that it holds nothing.
  defp unread(:failed), do: "EHOS could not read the cluster."
  defp unread(:refused), do: "You need a platform capability to see this."

  defp unread(_reading), do: nil

  defp nodes_empty(:unavailable), do: "EHOS could not list the nodes."
  defp nodes_empty(:available), do: "The cluster lists no nodes."

  defp used(nil, _key, _of), do: "not known"

  defp used(used, key, of),
    do: "#{format(key, Map.fetch!(used, key))} of #{format(key, Map.fetch!(of, key))}"

  defp measured(nil, _key), do: "not known"
  defp measured(used, key), do: format(key, Map.fetch!(used, key))

  # Without the quotas listed, none is known; with them, an environment without one has no namespace
  # yet.
  defp against(%{quota: nil}, _key, :unavailable), do: "not known"
  defp against(%{quota: nil}, _key, :available), do: "no quota yet"

  defp against(%{quota: quota, requested: requested}, key, _cluster) do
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

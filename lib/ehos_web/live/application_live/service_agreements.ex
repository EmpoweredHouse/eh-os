defmodule EhosWeb.ApplicationLive.ServiceAgreements do
  @moduledoc """
  Shows service agreements on the page of an environment of an application
  (`EhosWeb.ApplicationEnvironmentLive`, D-175): on a utility service's, the applications that ask
  to call it there, with "Agree" and "Withdraw" for whoever may deploy it there; on an
  application's, the utility services it asks to call there, and whether it may. Both show the hosts outside the installation that the service's version in force there
  names, and the application's side, which agrees to them; on an application's, with "Agree" and
  "Withdraw" for that side for whoever may approve its releases there. The sentences of a decision
  and of its refusal are here, and the API says them too (`EhosWeb.ServiceAgreementController`).
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :requests, :list, required: true
  attr :deploy?, :boolean, required: true

  @doc """
  The applications that ask to call the utility service there, and those agreed to, with "Agree"
  and "Withdraw" for whoever may deploy the service there.
  """
  @spec callers(map()) :: Phoenix.LiveView.Rendered.t()
  def callers(assigns) do
    assigns = assign(assigns, :hosts, service_hosts(assigns.requests))

    ~H"""
    <.table_card id="service-callers" title="Callers" count={length(@requests)}>
      <:description>
        These applications ask to call {@application.name} in {@environment.name}. An application can open a connection to {@application.name} only after a person who can deploy {@application.name} here agrees. Then EHOS gives the application the address of {@application.name}. The call carries no credential, so {@application.name} cannot tell its callers apart.
      </:description>
      <:notice :if={@hosts != []}>
        <.hosts_notice service={@application.name} hosts={@hosts} />
      </:notice>
      <:empty>
        <span id="no-service-callers">
          No callers. An application shows here when its deployment in {@environment.name} asks to call {@application.name}.
        </span>
      </:empty>

      <.table id="service-callers-list" rows={@requests} row_id={&"service-caller-#{&1.application}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application}</span>
        </:col>
        <:col :let={request} label="Service agreement">
          <.agreement_state request={request} />
        </:col>
        <:col :let={request} label="Application's side">
          <.side_state request={request} />
        </:col>
        <:col :let={request} :if={@deploy?} label="">
          <.button
            :if={is_nil(request.agreement) and request.asks}
            id={"agree-caller-#{request.application}"}
            phx-click="agree_caller"
            phx-value-caller={request.application}
          >
            Agree to request
          </.button>
          <.button
            :if={request.agreement}
            id={"withdraw-caller-#{request.application}"}
            phx-click="withdraw_caller"
            phx-value-caller={request.application}
          >
            Withdraw service agreement
          </.button>
        </:col>
      </.table>
    </.table_card>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :requests, :list, required: true
  attr :approve?, :boolean, default: false

  @doc """
  The utility services the application asks to call there, and whether it may, with the hosts each
  names there, and "Agree" and "Withdraw" for the application's side for whoever may approve its
  releases there.
  """
  @spec services(map()) :: Phoenix.LiveView.Rendered.t()
  def services(assigns) do
    ~H"""
    <.table_card id="services-called" title="Utility services" count={length(@requests)}>
      <:description>
        {@application.name} asks to call these utility services in {@environment.name}. It can call one only while a service agreement holds. A person who can deploy the utility service here agrees on the page of the utility service. While the service agreement holds, EHOS gives {@application.name} the address of the service in the variable that the table shows.
      </:description>
      <:notice :if={Enum.any?(@requests, &(&1.hosts != []))}>
        <.notice id="services-called-hosts">
          Some of these services send data to hosts outside the installation. What {@application.name} sends such a service can reach these hosts, though the authority of {@application.name} does not name them. Such a service agreement holds only after a person who can approve releases of {@application.name} here also agrees.
        </.notice>
      </:notice>
      <:empty>
        <span id="no-services-called">
          No utility services. A utility service shows here when the deployment of {@application.name} in {@environment.name} asks to call one.
        </span>
      </:empty>

      <.table id="services-called-list" rows={@requests} row_id={&"service-called-#{&1.service}"}>
        <:col :let={request} label="Utility service">
          <.link
            :if={request.service_id}
            navigate={~p"/applications/#{request.service}/environments/#{@environment.name}"}
            class="font-mono underline"
          >
            {request.service}
          </.link>
          <span :if={is_nil(request.service_id)} class="font-mono">{request.service}</span>
        </:col>
        <:col :let={request} label="Service agreement">
          <.agreement_state request={request} />
        </:col>
        <:col :let={request} label="Hosts it reaches through the service">
          <.hosts hosts={request.hosts} />
        </:col>
        <:col :let={request} label="Application's side">
          <.side_state request={request} />
        </:col>
        <:col :let={request} label="Address">
          <code class="text-xs">{Ehos.Cluster.service_variable(request.service)}</code>
        </:col>
        <:col :let={request} :if={@approve?} label="">
          <.button
            :if={request.agreement && request.application_side == :waiting}
            id={"agree-side-#{request.service}"}
            phx-click="agree_side"
            phx-value-service={request.service}
            phx-value-hosts={Enum.join(request.hosts, ",")}
          >
            Agree to hosts
          </.button>
          <.button
            :if={request.agreement && request.application_side == :agreed}
            id={"withdraw-side-#{request.service}"}
            phx-click="withdraw_side"
            phx-value-service={request.service}
          >
            Withdraw agreement to hosts
          </.button>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # D-175: the hosts that the service's version in force here names, which its callers reach
  # through it: the same for every row of its tab.
  defp service_hosts(requests), do: Enum.find_value(requests, [], &(&1.hosts != [] && &1.hosts))

  attr :service, :string, required: true
  attr :hosts, :list, required: true

  defp hosts_notice(assigns) do
    ~H"""
    <.notice id="service-hosts">
      {@service} sends data to these hosts outside the installation: <.hosts hosts={@hosts} />
      What an application sends {@service} can reach these hosts. A service agreement holds only after a person who can approve releases of the application here also agrees.
    </.notice>
    """
  end

  attr :hosts, :list, required: true

  @doc "Hosts outside the installation, each `host:port`, or \"none\"."
  @spec hosts(map()) :: Phoenix.LiveView.Rendered.t()
  def hosts(assigns) do
    ~H"""
    <span :if={@hosts == []} class="text-fg-tertiary">none</span>
    <span :for={host <- @hosts} class="block font-mono text-xs">{host}</span>
    """
  end

  attr :request, :map, required: true

  defp side_state(assigns) do
    ~H"""
    <%= case @request.application_side do %>
      <% :not_needed -> %>
        <span class="text-fg-tertiary">not needed</span>
      <% :waiting -> %>
        <.badge kind={:neutral}>waits</.badge>
      <% :agreed -> %>
        <.badge kind={:accent}>agreed</.badge>
        <span :if={@request.application_by} class="mt-1 block text-fg-tertiary">
          by {@request.application_by}
        </span>
    <% end %>
    """
  end

  attr :request, :map, required: true

  defp agreement_state(assigns) do
    ~H"""
    <%= cond do %>
      <% @request.agreement && @request.asks && @request.application_side == :waiting -> %>
        <.badge kind={:neutral}>agreed, waits for the application's side</.badge>
      <% @request.holds and @request.deployed -> %>
        <.badge kind={:accent}>agreed</.badge>
      <% @request.holds -> %>
        <.badge kind={:neutral}>agreed, service not deployed here</.badge>
      <% @request.agreement -> %>
        <.badge kind={:neutral}>agreed, no longer asked</.badge>
      <% @request.deployed -> %>
        <.badge kind={:neutral}>asks, not agreed</.badge>
      <% true -> %>
        <.badge kind={:neutral}>asks, service not deployed here</.badge>
    <% end %>
    <span :if={@request.agreement} class="mt-1 block text-fg-tertiary">
      {at(@request.agreement.inserted_at)}{if @request.by, do: " by #{@request.by}"}
    </span>
    <span
      :if={@request.from_template}
      id={"service-from-template-#{@request.service}"}
      class="mt-1 block text-fg-tertiary"
    >
      a copy from the environment template <span class="font-mono">{@request.from_template}</span>
    </span>
    """
  end

  # A utility service, an application or an environment, or only its name, as an API caller gave it.
  @typep named :: %{required(:name) => String.t(), optional(atom()) => term()}

  @doc "What the tab says of a service agreement given (`\"agree\"`) or withdrawn (D-175)."
  @spec agreed(String.t(), named(), named(), named()) :: String.t()
  def agreed("agree", service, caller, environment),
    do:
      "You agreed. #{caller.name} can call #{service.name} in #{environment.name}. " <>
        "EHOS starts the pods of #{caller.name} again with the address of #{service.name}."

  def agreed("withdraw", service, caller, environment),
    do:
      "You withdrew the service agreement. EHOS changes the network rules, and " <>
        "#{caller.name} cannot open a new connection to #{service.name} in " <>
        "#{environment.name}. EHOS starts the pods of #{caller.name} again without the address."

  @doc "What a page says of the application's side given (`\"agree\"`) or withdrawn (D-175)."
  @spec side_agreed(String.t(), named(), named(), named()) :: String.t()
  def side_agreed("agree", service, caller, environment),
    do:
      "You agreed for #{caller.name} to the hosts of #{service.name} in #{environment.name}. " <>
        "While #{caller.name} asks, it can call #{service.name}, and EHOS starts its pods " <>
        "again with the address."

  def side_agreed("withdraw", service, caller, environment),
    do:
      "You withdrew the agreement of #{caller.name} to the hosts of #{service.name} in " <>
        "#{environment.name}. #{caller.name} cannot open a new connection to #{service.name}, " <>
        "and EHOS starts its pods again without the address."

  @doc """
  What a page says of a refused agreement or withdrawal of the application's side (D-175), which
  the API says too.
  """
  @spec side_refusal(atom(), named(), named(), named()) :: String.t()
  def side_refusal(:hosts_changed, service, _caller, environment),
    do:
      "The hosts of #{service.name} in #{environment.name} are not the ones you were shown. " <>
        "Read the hosts again, then agree to them."

  def side_refusal(:forbidden, _service, caller, environment),
    do:
      "You cannot agree for #{caller.name} in #{environment.name}. Ask a person who manages " <>
        "role bindings for a role that grants ehos.release.approve for #{caller.name} there."

  def side_refusal(:no_hosts, service, _caller, environment),
    do:
      "#{service.name} sends data to no host outside the installation in #{environment.name}, " <>
        "so its service agreements need no agreement of the application."

  def side_refusal(:not_found, _service, _caller, _environment),
    do:
      "The utility service, the application, the environment or the service agreement does " <>
        "not exist, or the application has not agreed. A person who can deploy the service " <>
        "there gives the service agreement first."

  @doc """
  What the tab says of a refused service agreement or withdrawal (D-175), which the API says too.
  """
  @spec refusal(atom(), named(), named(), named()) :: String.t()
  def refusal(:forbidden, service, _caller, environment),
    do:
      "You cannot change the service agreements of #{service.name} in #{environment.name}. " <>
        "Ask a person who manages role bindings for a role that grants " <>
        "ehos.application.deploy for #{service.name} there."

  def refusal(:not_requested, service, caller, environment),
    do:
      "No deployment of #{caller.name} in #{environment.name} asks to call #{service.name}. " <>
        "Deploy a version whose ehos.yaml names #{service.name} in needs.services, then agree."

  def refusal(:too_many_callers, service, _caller, environment),
    do:
      "#{service.name} has #{Ehos.Cluster.max_callers()} service agreements in " <>
        "#{environment.name}, the most that EHOS gives. Withdraw one that no application " <>
        "needs, then agree."

  def refusal(:not_found, _service, _caller, _environment),
    do:
      "The utility service, the application, the environment or the service agreement does " <>
        "not exist."

  @doc "What the API says to a person who may not read an application's service agreements there."
  @spec listing_refusal(named(), named()) :: String.t()
  def listing_refusal(application, environment),
    do:
      "Reading the service agreements of #{application.name} in #{environment.name} needs " <>
        "ehos.application.deploy or ehos.application.register for it there, or " <>
        "ehos.release.approve for it there if it is not a utility service."
end

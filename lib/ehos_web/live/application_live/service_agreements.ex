defmodule EhosWeb.ApplicationLive.ServiceAgreements do
  @moduledoc """
  Shows service agreements on an environment's tab of an application's page (D-175): on a utility
  service's, the applications that ask to call it there, with "Agree" and "Withdraw" for whoever may
  deploy it there; on an application's, the utility services it asks to call there, and whether it
  may. The sentences of a decision and of its refusal are here, and the API says them too
  (`EhosWeb.ServiceAgreementController`).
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
    ~H"""
    <.section id="service-callers" title="Callers" explained="service-callers-why">
      <:description>
        These applications ask to call {@application.name} in {@environment.name}. An application can open a connection to {@application.name} only after a person who can deploy {@application.name} here agrees. Then EHOS gives the application the address of {@application.name}. The call carries no credential, so {@application.name} cannot tell its callers apart.
      </:description>

      <.table id="service-callers-list" rows={@requests} row_id={&"service-caller-#{&1.application}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application}</span>
        </:col>
        <:col :let={request} label="Service agreement">
          <.agreement_state request={request} />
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
        <:empty>
          <span id="no-service-callers">
            No callers. An application shows here when its deployment in {@environment.name} asks to call {@application.name}.
          </span>
        </:empty>
      </.table>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :requests, :list, required: true

  @doc "The utility services the application asks to call there, and whether it may."
  @spec services(map()) :: Phoenix.LiveView.Rendered.t()
  def services(assigns) do
    ~H"""
    <.section id="services-called" title="Utility services" explained="services-called-why">
      <:description>
        {@application.name} asks to call these utility services in {@environment.name}. It can call one only while a service agreement holds. A person who can deploy the utility service here agrees on the page of the utility service. While the service agreement holds, EHOS gives {@application.name} the address of the service in the variable that the table shows.
      </:description>

      <.table id="services-called-list" rows={@requests} row_id={&"service-called-#{&1.service}"}>
        <:col :let={request} label="Utility service">
          <.link
            :if={request.service_id}
            navigate={~p"/applications/#{request.service}?#{[environment: @environment.name]}"}
            class="font-mono underline"
          >
            {request.service}
          </.link>
          <span :if={is_nil(request.service_id)} class="font-mono">{request.service}</span>
        </:col>
        <:col :let={request} label="Service agreement">
          <.agreement_state request={request} />
        </:col>
        <:col :let={request} label="Address">
          <code class="text-xs">{Ehos.Cluster.service_variable(request.service)}</code>
        </:col>
      </.table>
    </.section>
    """
  end

  attr :request, :map, required: true

  defp agreement_state(assigns) do
    ~H"""
    <%= cond do %>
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
        "ehos.application.deploy or ehos.application.register for it there."
end

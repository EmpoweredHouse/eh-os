defmodule EhosWeb.WaitingPromotionsLive do
  @moduledoc """
  Lists the promotions waiting for the signed-in person's approval (D-105), at `/promotions`, for
  whoever holds `ehos.release.approve` anywhere: a process owner holds nothing else, so the
  applications' list does not lead them there. Each links to its review on the application's
  promotions page (`EhosWeb.PromotionsLive`). It is Home's "For you" in full (D-223), and Home
  shows its first rows (`EhosWeb.Home`); when it holds nothing, it says where promotions are asked
  for and listed, linked for whoever may open the applications.

  Below them, the service agreements whose application's side the person may give or withdraw
  (D-175): an application calls a utility service that sends data to hosts outside the
  installation, and the service agreement holds only once someone who may approve the
  application's releases there agrees to those hosts.

  Last, the service entries of environment templates whose application's side the person may give,
  withdraw or remove (D-188, D-190): an entry copies such a service into the application's
  previews only once that side has agreed to the hosts.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.release.approve", scope: :anywhere

  alias Ehos.Promotions
  alias Ehos.Services.Agreements, as: ServiceAgreements
  alias Ehos.TemplateEntries
  alias EhosWeb.ApplicationLive.ServiceAgreements, as: ServiceAgreementsView
  alias EhosWeb.ApplicationLive.ServiceEntries, as: ServiceEntriesView
  alias EhosWeb.TemplateServiceEntryController

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header title="For you" path={[{"Home", ~p"/"}]} />

      <.table_card id="waiting-promotions" title="Promotions" count={length(@waiting)}>
        <:description>
          These promotions wait for your decision. People tried each candidate in an ephemeral
          environment and asked to move it to production.
          <.docs_link path="architecture/operation/promotion.md">Promotion to production</.docs_link>
        </:description>
        <:notice>
          <p id="who-approves" class="text-sm text-fg-secondary">
            You approve or refuse a promotion with the process owner role or the administrator
            role. If a promotion changes the authority of its application, you also need the right
            to register the application. If four eyes is on, the person who deployed a candidate or
            asked for its promotion cannot approve it.
          </p>
        </:notice>
        <:empty>
          <span id="nothing-waiting">No promotions wait for your approval.</span>
          <span :if={@applications?} id="where-promotions-are">
            A promotion shows here when a person asks to promote a candidate that you can approve.
            To ask for a promotion or to see all promotions, open an application and select
            Candidates and promotions:
            <.link id="to-applications" navigate={~p"/applications"} class="underline">
              Applications
            </.link>
          </span>
          <span :if={not @applications?} id="where-promotions-are">
            A promotion shows here when a person asks to promote a candidate that you can approve.
          </span>
        </:empty>
        <.table
          id="waiting-promotions-table"
          rows={@waiting}
          row_id={&"waiting-#{&1.id}"}
        >
          <:col :let={promotion} label="Application">{promotion.application.name}</:col>
          <:col :let={promotion} label="To">{promotion.environment.name}</:col>
          <:col :let={promotion} label="From">{promotion.candidate.environment.name}</:col>
          <:col :let={promotion} label="Asked">
            {Calendar.strftime(promotion.inserted_at, "%Y-%m-%d %H:%M UTC")}
          </:col>
          <:col :let={promotion} label="">
            <.link
              id={"open-#{promotion.id}"}
              navigate={~p"/applications/#{promotion.application.name}/promotions/#{promotion.id}"}
              class="underline"
            >
              Review
            </.link>
          </:col>
        </.table>
      </.table_card>

      <.table_card
        :if={@service_sides != []}
        id="service-sides"
        title="Hosts that utility services reach for your applications"
        count={length(@service_sides)}
      >
        <:description>
          Each application here calls a utility service that sends data to hosts outside the
          installation.
        </:description>
        <:notice>
          <p id="service-sides-notice" class="text-sm text-fg-secondary">
            What the application sends the service can reach these hosts, though the authority of the application does not name them. The application can call the service only after you, or another person who can approve its releases, agree to the hosts. If you withdraw, the application cannot open a new connection to the service.
          </p>
        </:notice>
        <:empty>
          No utility service of your applications reaches hosts outside the installation.
        </:empty>

        <.table
          id="service-sides-list"
          rows={@service_sides}
          row_id={&"service-side-#{&1.environment.name}-#{&1.application}-#{&1.service}"}
        >
          <:col :let={side} label="Application">{side.application}</:col>
          <:col :let={side} label="Environment">{side.environment.name}</:col>
          <:col :let={side} label="Utility service">{side.service}</:col>
          <:col :let={side} label="Hosts">
            <ServiceAgreementsView.hosts hosts={side.hosts} />
          </:col>
          <:col :let={side} label="Your side">
            <span :if={side.application_side == :waiting}>waits</span>
            <span :if={side.application_side == :agreed}>
              agreed{if side.application_by, do: " by #{side.application_by}"}
            </span>
          </:col>
          <:col :let={side} label="">
            <.button
              :if={side.application_side == :waiting}
              id={"agree-side-#{side.environment.name}-#{side.application}-#{side.service}"}
              phx-click="agree_side"
              phx-value-service={side.service_id}
              phx-value-hosts={Enum.join(side.hosts, ",")}
              phx-value-application={side.application_id}
              phx-value-environment={side.environment.id}
            >
              Agree to hosts
            </.button>
            <.button
              :if={side.application_side == :agreed}
              id={"withdraw-side-#{side.environment.name}-#{side.application}-#{side.service}"}
              phx-click="withdraw_side"
              phx-value-service={side.service_id}
              phx-value-application={side.application_id}
              phx-value-environment={side.environment.id}
            >
              Withdraw agreement to hosts
            </.button>
          </:col>
        </.table>
      </.table_card>

      <.table_card
        :if={@entry_sides != []}
        id="entry-sides"
        title="Utility services copied into the pull request previews of your applications"
        count={length(@entry_sides)}
      >
        <:description>
          An environment template copies each of these utility services into the ephemeral
          environments of an application made from it.
        </:description>
        <:notice>
          <p id="entry-sides-notice" class="text-sm text-fg-secondary">
            You can remove an entry. Then the next deployment of the application there withdraws the copy. Some services send data to hosts outside the installation. Builds that no person reviewed run in those environments, and the data that they send to the copy can reach these hosts. EHOS makes such a copy only after you, or another person who can approve the releases of the application, agree to the hosts.
          </p>
        </:notice>
        <:empty>No environment template copies a utility service into your applications.</:empty>

        <.table
          id="entry-sides-list"
          rows={@entry_sides}
          row_id={&"entry-side-#{&1.listed.entry.id}"}
          align="middle"
        >
          <:col :let={placed} label="Application">
            <span class="font-mono">{placed.application}</span>
          </:col>
          <:col :let={placed} label="Environment template">
            <span class="font-mono">{placed.template.name}</span>
          </:col>
          <:col :let={placed} label="Utility service">
            <span class="font-mono">{placed.listed.service}</span>
          </:col>
          <:col :let={placed} label="Hosts">
            <ServiceAgreementsView.hosts hosts={placed.listed.hosts} />
          </:col>
          <:col :let={placed} label="Your side">
            <ServiceEntriesView.side listed={placed.listed} />
          </:col>
          <:col :let={placed} label="">
            <div class="flex flex-wrap gap-2">
              <.button
                :if={placed.listed.hosts != [] and placed.listed.application_side == :waiting}
                id={"agree-entry-#{placed.listed.entry.id}"}
                phx-click="agree_entry"
                phx-value-entry={placed.listed.entry.id}
              >
                Agree to hosts
              </.button>
              <.button
                :if={not is_nil(placed.listed.entry.application_agreed_at)}
                id={"withdraw-entry-#{placed.listed.entry.id}"}
                phx-click="withdraw_entry"
                phx-value-entry={placed.listed.entry.id}
              >
                Withdraw agreement to hosts
              </.button>
              <.button
                id={"remove-entry-#{placed.listed.entry.id}"}
                variant="danger"
                phx-click="remove_entry"
                phx-value-entry={placed.listed.entry.id}
                data-confirm={"Remove the service entry #{placed.listed.service} for #{placed.application} from the environment template #{placed.template.name}? The next deployment of #{placed.application} in an ephemeral environment made from it withdraws the copy there. Only a person who can deploy #{placed.listed.service} can add the entry again."}
              >
                Remove service entry
              </.button>
            </div>
          </:col>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    {held, socket} = EhosWeb.Authorize.held(socket)

    {:ok,
     socket
     |> assign(:page_title, "For you")
     |> assign(:waiting, Promotions.waiting(scope))
     |> assign(:service_sides, ServiceAgreements.for_approver(scope))
     |> assign(:entry_sides, TemplateEntries.service_entries_for_approver(scope))
     |> assign(
       :applications?,
       EhosWeb.Authorize.permits?(held, EhosWeb.ApplicationsLive.__authorize__())
     )}
  end

  @impl true
  # D-175: an event can carry any ids, or none; the decision checks them and records a refusal.
  # The names it says are those of the row the page showed, and none for a row it did not.
  def handle_event(action, params, socket) when action in ["agree_side", "withdraw_side"] do
    scope = socket.assigns.current_scope
    shown = Enum.find(socket.assigns.service_sides, &shown?(&1, params))
    [service, caller, environment] = named(shown)

    socket =
      case decide(action, scope, ids(params), shown_hosts(params)) do
        {:ok, _agreement} ->
          verb = String.trim_trailing(action, "_side")
          said = ServiceAgreementsView.side_agreed(verb, service, caller, environment)
          put_flash(socket, :info, said)

        {:error, reason} ->
          said = ServiceAgreementsView.side_refusal(reason, service, caller, environment)
          put_flash(socket, :error, said)
      end

    {:noreply, assign(socket, :service_sides, ServiceAgreements.for_approver(scope))}
  end

  # D-188, D-190: an entry's application's side, and its removal, for a row the page showed, named
  # by that row; the decision checks each name again, and the hosts shown against those in force.
  def handle_event(action, params, socket)
      when action in ["agree_entry", "withdraw_entry", "remove_entry"] do
    scope = socket.assigns.current_scope
    id = params["entry"]

    socket =
      case Enum.find(socket.assigns.entry_sides, &(&1.listed.entry.id == id)) do
        nil ->
          put_flash(
            socket,
            :error,
            "This service entry is no longer listed here. The page lists the entries again."
          )

        placed ->
          # The hosts the page showed, which the decision holds to those in force.
          entry_decided(socket, action, placed, placed.listed.hosts)
      end

    {:noreply, assign(socket, :entry_sides, TemplateEntries.service_entries_for_approver(scope))}
  end

  defp entry_decided(socket, action, placed, shown) do
    names = {placed.template.name, placed.application, placed.listed.service}

    case decide_entry(action, socket.assigns.current_scope, names, shown) do
      {:ok, _done} ->
        put_flash(socket, :info, entry_said(action, names))

      {:error, :not_found} when action == "withdraw_entry" ->
        put_flash(socket, :error, agreement_gone(names))

      {:error, reason} ->
        put_flash(socket, :error, entry_refused(reason, names))
    end
  end

  defp decide_entry("agree_entry", scope, {template, application, service}, shown),
    do: TemplateEntries.agree_service_entry(scope, application, template, service, shown)

  defp decide_entry("withdraw_entry", scope, {template, application, service}, _shown),
    do: TemplateEntries.withdraw_service_entry(scope, application, template, service)

  defp decide_entry("remove_entry", scope, {template, application, service}, _shown),
    do: TemplateEntries.remove_service_entry(scope, application, template, service)

  defp agreement_gone({template, application, service}),
    do:
      "The agreement of #{application} to the hosts of #{service} on the environment template " <>
        "#{template} is no longer given. The page lists the entries again."

  defp entry_refused(:forbidden, {_template, application, _service}),
    do:
      "You cannot change the service entries of #{application}. It needs ehos.release.approve " <>
        "over #{application}. Ask a person who manages role bindings for a role that grants it."

  defp entry_refused(:not_found, {template, application, service}),
    do:
      "The service entry #{service} for #{application} on the environment template #{template} " <>
        "is no longer there. The page lists the entries again."

  defp entry_refused(reason, {template, application, _service}),
    do: TemplateServiceEntryController.message(reason, application, template)

  defp entry_said("agree_entry", {template, application, service}),
    do:
      "You agreed for #{application} to the hosts of #{service} on the environment template " <>
        "#{template}. The next deployment of #{application} in an ephemeral environment made " <>
        "from it can copy #{service} there."

  defp entry_said("withdraw_entry", {template, application, service}),
    do:
      "You withdrew the agreement of #{application} to the hosts of #{service} on the " <>
        "environment template #{template}. The next deployment of #{application} in an " <>
        "ephemeral environment made from it withdraws the copy there."

  defp entry_said("remove_entry", {template, application, service}),
    do:
      "You removed the service entry #{service} for #{application} from the environment " <>
        "template #{template}. The next deployment of #{application} in an ephemeral " <>
        "environment made from it withdraws the copy there."

  defp decide("agree_side", scope, [service_id, application_id, environment_id], shown),
    do:
      ServiceAgreements.agree_for_application(
        scope,
        service_id,
        application_id,
        environment_id,
        shown
      )

  defp decide("withdraw_side", scope, [service_id, application_id, environment_id], _shown),
    do:
      ServiceAgreements.withdraw_for_application(
        scope,
        service_id,
        application_id,
        environment_id
      )

  # The service, the application and the environment of the row the page showed, as a sentence
  # names them; none for a row it did not show.
  defp named(nil), do: [%{name: ""}, %{name: ""}, %{name: ""}]

  defp named(side),
    do: [%{name: side.service}, %{name: side.application}, %{name: side.environment.name}]

  # D-175: the hosts the page showed the person, which the decision holds to the hosts in force.
  defp shown_hosts(%{"hosts" => hosts}) when is_binary(hosts),
    do: String.split(hosts, ",", trim: true)

  defp shown_hosts(_params), do: []

  defp shown?(side, params),
    do: [side.service_id, side.application_id, side.environment.id] == ids(params)

  defp ids(params) do
    for key <- ["service", "application", "environment"] do
      case params do
        %{^key => value} when is_binary(value) -> value
        _other -> ""
      end
    end
  end
end

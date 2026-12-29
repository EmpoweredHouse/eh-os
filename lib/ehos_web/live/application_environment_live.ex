defmodule EhosWeb.ApplicationEnvironmentLive do
  @moduledoc """
  The page of one environment of an application (D-230), at
  `/applications/:name/environments/:environment`, under its tab Environments, with a switcher to
  the others the reader may see. It opens to whoever holds `ehos.application.register` or
  `ehos.application.deploy` there.

  It shows the deployment in force, with its image and manifest digests, its state and its
  address, and why EHOS could not write the description of its business (D-EI); then the
  deployments and refusals before it, with why each failed or was refused, and "Deploy" for a
  holder of `ehos.application.deploy` there. Then the agreements its deployment asks for: other
  applications' sign-in, the company's people and mail, and the service agreements of a utility
  service and its callers, with "Agree" and "Withdraw" for whoever may decide them. Then the queue of the application's events there and its parked messages, read from the
  cluster while the page shows; and the data sessions open there, as `Ehos.DataAccess.list/3`
  decides who sees them.

  The page is read again when a deployment there moves: all of it for one of this application,
  its agreements for another's.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Environment
  import EhosWeb.ApplicationLive.Frame
  import EhosWeb.DataSessionComponents
  import EhosWeb.EnvironmentComponents, only: [event_queue: 1, state: 1]

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.DataAccess
  alias Ehos.Deployments
  alias Ehos.DomainFeed
  alias Ehos.EiExport
  alias Ehos.Landscape
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.People.Agreements, as: PeopleAgreements
  alias Ehos.Principals
  alias Ehos.Services.Agreements, as: ServiceAgreements
  alias Ehos.SignIn.Agreements
  alias Ehos.Telemetry
  alias EhosWeb.ApplicationLive.ServiceAgreements, as: ServiceAgreementsView
  alias EhosWeb.ApplicationLive.Tabs
  alias EhosWeb.EnvironmentComponents

  # How often the operator's report of an environment is read again while its page is shown: the
  # operator writes it on its pass, every 30 seconds (#2375).
  @refresh_ms 30_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="environments"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
        environment={@environment}
        environments={@tabs}
        logs?={@logs?}
      />

      <.landscape_note description={@description} />

      <.deployments
        application={@application}
        environment={@environment}
        history={@history}
        streams={@streams}
        deploy?={@deploy?}
        graph?={@graph?}
        waiting={@waiting}
        undescribed={@undescribed}
        ei_export={@ei_export}
      />

      <.sign_in_requests
        :if={@sign_in != []}
        application={@application}
        environment={@environment}
        requests={@sign_in}
        deploy?={@deploy?}
      />

      <.people_reading
        :if={@people}
        application={@application}
        environment={@environment}
        request={@people}
      />

      <.mail_sending
        :if={@mail}
        application={@application}
        environment={@environment}
        request={@mail}
      />

      <%!-- D-175: a utility service's callers, or the utility services an application calls. --%>
      <ServiceAgreementsView.callers
        :if={@application.kind == :service}
        application={@application}
        environment={@environment}
        requests={@service_agreements}
        deploy?={@deploy?}
      />

      <ServiceAgreementsView.services
        :if={@application.kind == :application and @service_agreements != []}
        application={@application}
        environment={@environment}
        requests={@service_agreements}
        approve?={@approve?}
      />

      <%!-- D-206, D-216: the queue of events here, of this application alone. --%>
      <.event_queue
        state={@state}
        applications={MapSet.new([@application.name])}
        deployable={if(@deploy?, do: MapSet.new([@application.name]), else: MapSet.new())}
      />

      <.section :if={is_list(@data_sessions)} id="data-sessions" title="Data sessions">
        <:description>
          <%= if @data_every? do %>
            These people have a data session open on the database of {@application.name} in {@environment.name}. A data session gives one person a database role of their own until it ends. If you end a session here, EHOS takes away the access of its database role to the data and closes its connections.
          <% else %>
            These are your own data sessions open on the database of {@application.name} in {@environment.name}. A person who manages role bindings here sees the data sessions of every person.
          <% end %>
        </:description>

        <.notice :if={@data_outside} id="data-sessions-outside">
          The database of {@application.name} in {@environment.name} is outside the installation.
          EHOS opens no data session there. The administrator of that database gives a person a
          way in through its provider, as a member of {@data_outside}_read or {@data_outside}_write.
        </.notice>

        <.data_sessions
          :if={is_nil(@data_outside)}
          id="data-sessions-list"
          sessions={@data_sessions}
          people={@data_people}
          viewer_id={@current_scope.person.id}
        >
          <:empty>
            <span :if={@data_every?} id="no-data-sessions">
              No open data sessions. A data session shows here while a person who may read the data of {@application.name} here has one open.
            </span>
            <span :if={not @data_every?} id="no-data-sessions">
              You have no open data session here. Your data session shows here from when you open it until it ends.
            </span>
          </:empty>
        </.data_sessions>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    socket = socket |> Tabs.assign_environments() |> Tabs.assign_frame()

    # D-65, and D-70: the sign-in section lists other applications' deployments there, so the page
    # listens to the moves in each environment it may show.
    {:ok,
     socket
     |> Tabs.listen(Enum.map(socket.assigns.tabs, &{:environment, &1.id}))
     |> assign(environment: nil, state: :pending, refresh: nil, asking: nil, hidden?: false)
     |> assign(history: nil, waiting: nil, graph?: false, description: nil)
     |> assign(deploy?: false, approve?: false, logs?: false)
     |> assign(sign_in: [], people: nil, mail: nil, service_agreements: [])
     |> assign(data_sessions: nil, data_people: %{}, data_every?: false, data_outside: nil)
     |> assign(:data_binding, nil)
     |> stream_configure(:past, dom_id: &past_id/1)
     |> stream(:past, [])}
  end

  @impl true
  # D-223: an environment the reader may not see is not named as one that exists.
  def handle_params(%{"environment" => name}, _uri, socket) do
    case Enum.find(socket.assigns.tabs, &(&1.name == name)) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "You cannot see #{socket.assigns.application.name} in #{name}.")
         |> Tabs.to_overview()}

      environment ->
        # D-239: the browser's title names the environment and its application.
        {:noreply,
         socket
         |> assign(:page_title, "#{environment.name} · #{socket.assigns.application.name}")
         |> opened(environment)
         |> open_tab(environment)
         |> read_status()}
    end
  end

  # The queue of events read for one environment is shown only on its page: another starts from
  # no queue, so a read of another environment never shows here.
  defp opened(%{assigns: %{environment: %{id: id}}} = socket, %{id: id}), do: socket
  defp opened(socket, _another), do: assign(socket, :state, :pending)

  defp open_tab(socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    with {:ok, history} <- Deployments.history(scope, application, environment),
         {:ok, sign_in} <- Agreements.requests(scope, application, environment),
         {:ok, people} <- PeopleAgreements.status(scope, application, environment),
         {:ok, mail} <- MailAgreements.status(scope, application, environment),
         {:ok, services} <- ServiceAgreements.requests(scope, application, environment) do
      socket
      |> assign(:sign_in, sign_in)
      |> assign(:people, people)
      |> assign(:mail, mail)
      |> assign(:service_agreements, services)
      |> assign(:data_binding, Ehos.Resources.used_binding(environment, application, "postgres"))
      |> assign_data_sessions(application, environment)
      |> assign(:environment, environment)
      # D-93: its logs, for whoever may read them there.
      |> assign(:logs?, Telemetry.readable?(scope, application, environment))
      # The list is streamed, and only the rest is kept, with the number of its rows for its card.
      |> assign(
        :history,
        history |> Map.delete(:before) |> Map.put(:before_count, length(history.before))
      )
      # D-170: why the deployment in force waits for its data on a database outside.
      |> then(
        &assign(
          &1,
          :waiting,
          history.in_force &&
            Deployments.waiting(
              history.in_force.deployment,
              application,
              environment,
              &1.assigns.data_binding
            )
        )
      )
      # D-EI: why the domain feed holds no description of the deployment in force.
      |> assign(:undescribed, undescribed(history.in_force))
      # D-EI: why EHOS refused the export document of the deployment in force.
      |> assign(:ei_export, EiExport.shown(history.in_force && history.in_force.deployment))
      # D-134: whether the deployment in force carried graph documents to draw.
      |> assign(
        :graph?,
        history.in_force != nil and Landscape.carried?(history.in_force.deployment.id)
      )
      # #1079: how the landscape there draws it, from its latest active deployment.
      |> assign(:description, Deployments.landscape_description(application.id, environment.id))
      |> assign(
        :deploy?,
        Authority.allowed?(
          scope.person,
          "ehos.application.deploy",
          {:application, application.id, environment.id}
        )
      )
      # D-175: who may agree for the application's side to a utility service's hosts.
      |> assign(
        :approve?,
        Authority.allowed?(
          scope.person,
          "ehos.release.approve",
          {:application, application.id, environment.id}
        )
      )
      |> stream(:past, history.before, reset: true)
    else
      {:error, :forbidden} -> Tabs.no_longer_visible(socket, environment)
    end
  end

  defp undescribed(nil), do: nil

  defp undescribed(%{deployment: %{id: id}}) do
    case DomainFeed.states([id]) do
      %{^id => %{outcome: "failed", reason: reason}} -> reason
      _described_waiting_or_not_activated -> nil
    end
  end

  # D-206, D-216: the queue of events, read from the cluster after the page shows, and again every
  # few seconds while it shows. One read at a time: a request or a tick during a read of the same
  # environment waits for the read after it. A read of another environment, the one shown before,
  # is stopped first, so at most one runs.
  defp read_status(%{assigns: %{environment: %{name: name}, asking: name}} = socket), do: socket

  defp read_status(%{assigns: %{environment: %{name: name}}, redirected: nil} = socket) do
    if connected?(socket) do
      socket
      |> cancel_async(:status)
      |> assign(:asking, name)
      |> start_async(:status, fn -> Ehos.Environments.shown_status(name) end)
    else
      socket
    end
  end

  defp read_status(socket), do: socket

  @impl true
  # D-65: a deployment moved there, by the poller or a decision: this application's moves the
  # whole page, another's its sign-in section and its callers.
  def handle_info({Deployments, :moved, deployment}, socket) do
    case socket.assigns do
      %{environment: %{id: id} = environment, application: %{id: application_id}}
      when id == deployment.environment_id and application_id == deployment.application_id ->
        {:noreply, open_tab(socket, environment)}

      %{environment: %{id: id} = environment} when id == deployment.environment_id ->
        {:noreply, sign_in_again(socket, environment)}

      _other ->
        {:noreply, socket}
    end
  end

  # What nothing announces, read again while the page shows: the queue of events and the
  # description of the deployment in force.
  # #2375: a page in a hidden tab reads nothing, and reads again when it is shown.
  def handle_info(:refresh, %{assigns: %{hidden?: true}} = socket),
    do: {:noreply, assign(socket, :refresh, nil)}

  # A description is written after the deployment is activated, and nothing announces its outcome.
  def handle_info(:refresh, %{assigns: %{history: %{in_force: in_force}}} = socket),
    do: {:noreply, socket |> assign(:undescribed, undescribed(in_force)) |> read_status()}

  def handle_info(:refresh, socket), do: {:noreply, read_status(socket)}

  @impl true
  def handle_async(:status, result, socket) do
    # One timer: a read asked between two, as after a request about a parked message, replaces it.
    _left = if timer = socket.assigns.refresh, do: Process.cancel_timer(timer)

    state =
      case result do
        {:ok, answer} -> state(answer)
        {:exit, reason} -> state({:error, reason})
      end

    {:noreply,
     assign(socket,
       state: state,
       asking: nil,
       refresh: Process.send_after(self(), :refresh, @refresh_ms)
     )}
  end

  # A binding removed since the page opened is handled as open_tab/2 handles it. Another
  # application's deployment there also changes who asks to call a utility service (D-175).
  defp sign_in_again(socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    with {:ok, sign_in} <- Agreements.requests(scope, application, environment),
         {:ok, services} <- ServiceAgreements.requests(scope, application, environment) do
      socket |> assign(:sign_in, sign_in) |> assign(:service_agreements, services)
    else
      {:error, :forbidden} -> open_tab(socket, environment)
    end
  end

  @impl true
  # #2375: the browser's tab hidden or shown, as the queue's hook tells it. A page shown again
  # whose read was skipped while hidden reads at once.
  def handle_event("shown", %{"hidden" => true}, socket),
    do: {:noreply, assign(socket, :hidden?, true)}

  def handle_event("shown", %{"hidden" => false}, %{assigns: %{refresh: nil}} = socket),
    do: {:noreply, socket |> assign(:hidden?, false) |> read_status()}

  def handle_event("shown", %{"hidden" => false}, socket),
    do: {:noreply, assign(socket, :hidden?, false)}

  # D-216: a parked message of the application delivered again, or dropped, by the operator on
  # its next pass; the decision checks that the reader may ask.
  def handle_event("parked", params, %{assigns: %{environment: %{} = environment}} = socket) do
    {kind, said} =
      EnvironmentComponents.request_parked(socket.assigns.current_scope, environment, params)

    {:noreply, socket |> put_flash(kind, said) |> read_status()}
  end

  def handle_event("parked", _params, socket), do: {:noreply, socket}

  # D-70: an event can name any client, or none; the decision checks it and records a refusal.
  def handle_event(action, params, %{assigns: %{environment: %{} = environment}} = socket)
      when action in ["agree", "withdraw"] do
    %{current_scope: scope, application: application} = socket.assigns
    client = if is_map(params) and is_binary(params["client"]), do: params["client"], else: ""

    decided =
      case action do
        "agree" -> Agreements.agree(scope, client, application, environment)
        "withdraw" -> Agreements.withdraw(scope, client, application, environment)
      end

    socket =
      case decided do
        {:ok, _agreement} ->
          put_flash(socket, :info, agreed(action, client, application, environment))

        {:error, reason} ->
          put_flash(socket, :error, agreement_refusal(reason, application, environment))
      end

    {:noreply, open_tab(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["agree", "withdraw"],
    do: {:noreply, socket}

  # D-175: on a utility service's page, an event can name any caller, or none; the decision checks
  # it and records a refusal.
  def handle_event(action, params, %{assigns: %{environment: %{} = environment}} = socket)
      when action in ["agree_caller", "withdraw_caller"] do
    %{current_scope: scope, application: service} = socket.assigns
    name = if is_map(params) and is_binary(params["caller"]), do: params["caller"], else: ""
    caller = Applications.get_application_by_name(name)
    caller_id = (caller && caller.id) || name

    decided =
      case action do
        "agree_caller" ->
          ServiceAgreements.agree(scope, service.id, caller_id, environment.id)

        "withdraw_caller" ->
          ServiceAgreements.withdraw(scope, service.id, caller_id, environment.id)
      end

    said = %{name: name}

    socket =
      case decided do
        {:ok, _agreement} ->
          put_flash(
            socket,
            :info,
            ServiceAgreementsView.agreed(
              String.trim_trailing(action, "_caller"),
              service,
              said,
              environment
            )
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            ServiceAgreementsView.refusal(reason, service, said, environment)
          )
      end

    {:noreply, open_tab(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["agree_caller", "withdraw_caller"],
    do: {:noreply, socket}

  # D-175: on an application's page, the application's side of a service agreement for a utility
  # service that names hosts. An event can name any service, or none; the decision checks it and
  # records a refusal.
  def handle_event(action, params, %{assigns: %{environment: %{} = environment}} = socket)
      when action in ["agree_side", "withdraw_side"] do
    %{current_scope: scope, application: caller} = socket.assigns
    name = if is_map(params) and is_binary(params["service"]), do: params["service"], else: ""
    service = Applications.get_application_by_name(name)
    service_id = (service && service.id) || name

    decided =
      case action do
        "agree_side" ->
          ServiceAgreements.agree_for_application(
            scope,
            service_id,
            caller.id,
            environment.id,
            shown_hosts(params)
          )

        "withdraw_side" ->
          ServiceAgreements.withdraw_for_application(scope, service_id, caller.id, environment.id)
      end

    said = %{name: name}
    verb = String.trim_trailing(action, "_side")

    socket =
      case decided do
        {:ok, _agreement} ->
          put_flash(
            socket,
            :info,
            ServiceAgreementsView.side_agreed(verb, said, caller, environment)
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            ServiceAgreementsView.side_refusal(reason, said, caller, environment)
          )
      end

    {:noreply, open_tab(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["agree_side", "withdraw_side"],
    do: {:noreply, socket}

  # D-116: the event can name any session, or none; ending it decides, as the API's does, and
  # records a refusal.
  def handle_event(
        "end_data_session",
        %{} = params,
        %{assigns: %{environment: %{} = environment}} = socket
      ) do
    scope = socket.assigns.current_scope

    socket =
      case DataAccess.end_session(scope, params["id"]) do
        {:ok, session} -> put_flash(socket, :info, ended(session, scope))
        {:error, reason} -> put_flash(socket, :error, refused(reason))
      end

    {:noreply, open_tab(socket, environment)}
  end

  def handle_event("end_data_session", _params, socket), do: {:noreply, socket}

  # D-175: the hosts the page showed the person, which the decision holds to the hosts in force.
  defp shown_hosts(%{"hosts" => hosts}) when is_binary(hosts),
    do: String.split(hosts, ",", trim: true)

  defp shown_hosts(_params), do: []

  # D-116: the open data sessions there, as the API lists them, for whoever may list them; the
  # section is not shown to anyone else, and asking whether they may records nothing.
  defp assign_data_sessions(socket, application, environment) do
    case DataAccess.open_sessions(socket.assigns.current_scope, application, environment) do
      {whose, sessions} ->
        assign(socket,
          data_outside: outside_schema(socket.assigns.data_binding),
          data_sessions: sessions,
          data_people: Principals.labels(Enum.map(sessions, & &1.person_id)),
          data_every?: whose == :every
        )

      :none ->
        assign(socket, data_sessions: nil, data_people: %{}, data_every?: false)
    end
  end

  # D-170: the schema whose groups a person asks for, where the application's database there, as a
  # deployment used it, is outside the installation; nil where it is not, or where it has none.
  defp outside_schema(%{resource: %{provider: "external"}, schema: schema}), do: schema
  defp outside_schema(_instance_or_none), do: nil
end

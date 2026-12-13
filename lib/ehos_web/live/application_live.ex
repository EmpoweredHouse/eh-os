defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  Shows one application: its builds; its roles, as the versions of its manifest in force in each
  environment (D-32); a tab for each environment, with what is deployed there (D-52); and a tab
  for what each environment template gives its ephemeral environments: secrets, role entries and
  a standing people agreement (D-161).

  The Roles tab says, for each environment, which version is in force, how it came there, and
  whether the deployment in force carries it; and, for each version, whether it is the latest,
  where it is in force and deployed, how it arrived, and what changed from the version before it
  It has no action of its own: only a deployment puts a version in force, in production a
  promotion's. An environment that still keeps a version activated by hand, as an older EHOS allowed, is marked, until its
  next deployment puts that deployment's version in force.

  The page opens to anyone who holds `ehos.application.register` or `ehos.application.deploy` within
  the application, in the frame of the application (D-223): its header and the row of tabs that
  `EhosWeb.Objects` gives the reader. Without a tab it is the Overview: where the application runs,
  the first 5 environments the reader may see, and its latest builds for whoever may read them. The
  Environments tab, `?tab=environments`, lists every such environment, production first, each
  saying what runs there and when an ephemeral one expires. The Access tab, `?tab=roles`, is for
  holders of the first, where they hold it; a version's roles open in a row of their own under it.
  The Previews tab, `?tab=template-defaults` (the address keeps the API's name for its secrets,
  secret defaults), is for whoever may manage the application's secrets, set its role entries or
  set its standing people agreement, each part for its own holders. The Secrets tab,
  `?tab=secrets&environment=<name>`, shows the secrets of one environment, the first without a
  name.

  The page of an environment, `?environment=<name>`, is for holders of either there, with a
  switcher to the others: the deployment in force, with its image and manifest digests, its state
  and its address, then the deployments and refusals before it, with why each failed or was
  refused, and "Deploy" for a holder of `ehos.application.deploy` there; then its agreements, the
  queue of the application's events there and its parked messages, read from the cluster every 5
  seconds. The open page is read again when one of the application's deployments there moves.

  The Builds tab, `?tab=builds`, is for whoever may read the application's builds: the
  builds its CI registered, newest first, filtered by a ref GitHub's token named (`&ref=`), each
  with what the token named, linked, and what the run stated, as text; and, for a holder of
  `ehos.application.deploy` in one of the application's ephemeral environments, "Deploy to an
  ephemeral environment", which opens the deploy page for that build (`EhosWeb.DeployLive`). A build
  that runs in one of the application's ephemeral environments offers "Remove <environment>" in its
  place, to whoever may remove it, which opens the typed removal under the builds.

  An environment's tab also lists the other applications whose pages ask, by their deployment in
  force there, for credentials for this one, and those agreed to, with "Agree" and "Withdraw" for
  a holder of `ehos.application.deploy` there. A utility service's tab lists the applications that
  ask to call it there, with "Agree" and "Withdraw" for the same holder; an application's lists
  the utility services it asks to call there, and whether a service agreement holds (D-175).

  An environment's tab lists the data sessions open there (D-116): every one for whoever manages
  role bindings there, their own for a person who may open one, as `Ehos.DataAccess.list/3`
  decides, each with "End data session"; anyone else sees no such section.

  This module reads, decides and moves between tabs; each tab's part is shown by its own module
  beside it: `EhosWeb.ApplicationLive.Builds`, `EhosWeb.ApplicationLive.Roles`,
  `EhosWeb.ApplicationLive.Environment`, `EhosWeb.ApplicationLive.Secrets`,
  `EhosWeb.ApplicationLive.ServiceAgreements` and `EhosWeb.ApplicationLive.TemplateEntries`.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Builds
  import EhosWeb.DataSessionComponents
  import EhosWeb.EnvironmentComponents, only: [event_queue: 1, state: 1]
  import EhosWeb.ApplicationLive.Environment
  import EhosWeb.ApplicationLive.Roles
  import EhosWeb.ApplicationLive.Secrets
  import EhosWeb.ApplicationLive.TemplateEntries
  import EhosWeb.ApplicationLive.ServiceEntries
  import EhosWeb.ApplicationLive.Previews, only: [previews_head: 1, previews_limits: 1]

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.DataAccess
  alias Ehos.Deployments
  alias Ehos.Landscape
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.People.Agreements, as: PeopleAgreements
  alias Ehos.Principals
  alias Ehos.Secrets
  alias Ehos.Services.Agreements, as: ServiceAgreements
  alias Ehos.SignIn.Agreements
  alias Ehos.Telemetry
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.ApplicationLive.Previews
  alias EhosWeb.ApplicationLive.ServiceAgreements, as: ServiceAgreementsView
  alias EhosWeb.Authorize
  alias EhosWeb.EnvironmentComponents
  alias EhosWeb.EnvironmentRemoval

  # How often the operator's report of an environment is read again while its page is shown: the
  # operator writes it on its pass, every 30 seconds (#2375).
  @refresh_ms 30_000

  @form_failed "The form failed after you sent it, so the page can show an old list. " <>
                 "Check the list before you set the value again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header
        title={if(@view == :environment, do: @environment.name, else: @application.name)}
        path={header_path(assigns)}
        switcher={if(@view == :environment, do: switcher(assigns))}
      >
        <:actions :if={@view == :environment}>
          <.environment_links application={@application} environment={@environment} logs?={@logs?} />
        </:actions>
      </.object_header>
      <p id="application-kind" class="-mt-3 text-sm text-fg-secondary">
        <%= if @view == :environment do %>
          {environment_kind(@environment, @application)}
        <% else %>
          {Format.kind(@application.kind)} · {if @application.kind == :service,
            do:
              "This page shows the versions of the utility service, and what is deployed in each environment.",
            else:
              "This page shows the roles of the application in each environment, and what is deployed there."}
          <.docs_link path="architecture/operation/deployment-lifecycle.md">
            A deployment and its lifecycle
          </.docs_link>
        <% end %>
      </p>
      <.object_tabs tabs={tabs(@object.tabs, assigns)} active={active_tab(assigns)} />

      <%!-- The overview: where it runs and its latest builds, 5 rows each. --%>
      <.places
        :if={@tab == :overview}
        id="where-it-runs"
        title="Where it runs"
        application={@application}
        places={@places}
        limit={5}
      />
      <.latest_builds
        :if={@tab == :overview and @builds?}
        application={@application}
        builds={@builds}
        running={@builds_running}
      />

      <.places
        :if={@tab == :environments}
        id="application-environments"
        title="Environments"
        application={@application}
        places={@places}
      />

      <%!-- The page of one environment (D-223). --%>
      <%= if @view == :environment do %>
        <.landscape_note description={@description} />

        <.deployments
          :if={is_nil(@setting)}
          application={@application}
          environment={@environment}
          history={@history}
          streams={@streams}
          deploy?={@deploy?}
          graph?={@graph?}
          waiting={@waiting}
        />

        <.sign_in_requests
          :if={is_nil(@setting) and @sign_in != []}
          application={@application}
          environment={@environment}
          requests={@sign_in}
          deploy?={@deploy?}
        />

        <.people_reading
          :if={is_nil(@setting) and @people}
          application={@application}
          environment={@environment}
          request={@people}
        />

        <.mail_sending
          :if={is_nil(@setting) and @mail}
          application={@application}
          environment={@environment}
          request={@mail}
        />

        <%!-- D-175: a utility service's callers, or the utility services an application calls. --%>
        <ServiceAgreementsView.callers
          :if={is_nil(@setting) and @application.kind == :service}
          application={@application}
          environment={@environment}
          requests={@service_agreements}
          deploy?={@deploy?}
        />

        <ServiceAgreementsView.services
          :if={is_nil(@setting) and @application.kind == :application and @service_agreements != []}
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

        <.section
          :if={is_nil(@setting) and is_list(@data_sessions)}
          id="data-sessions"
          title="Data sessions"
        >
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
      <% end %>

      <%!-- The tab Secrets: the secrets of one environment, picked in the card. --%>
      <%= if @view == :secrets do %>
        <nav id="secrets-environments" aria-label="Environment" class="flex flex-wrap gap-2">
          <.link
            :for={environment <- @tabs}
            id={"secrets-environment-#{environment.name}"}
            patch={
              ~p"/applications/#{@application.name}?#{[tab: "secrets", environment: environment.name]}"
            }
            aria-current={@environment && environment.id == @environment.id && "page"}
            class={[
              "rounded-sm border px-2.5 py-1 font-mono text-[12.5px]",
              if(@environment && environment.id == @environment.id,
                do: "border-accent-border text-fg",
                else: "border-line-faint text-fg-secondary hover:text-fg"
              )
            ]}
          >
            {environment.name}
          </.link>
        </nav>

        <p :if={is_nil(@environment)} id="secrets-no-environment" class="text-sm">
          No environments that you can see. The secrets of {@application.name} show here for each
          environment where you manage its secrets or deploy it.
        </p>

        <p
          :if={@environment && is_nil(@secrets)}
          id="secrets-not-yours"
          class="text-sm"
        >
          You cannot see the secrets of {@application.name} in {@environment.name}. This needs
          ehos.secret.manage or ehos.application.deploy there. Pick another environment, or ask an
          administrator for a role binding.
        </p>

        <.secrets
          :if={@environment && @secrets}
          application={@application}
          environment={@environment}
          secrets={@secrets}
          manage?={@secrets_manage?}
          form={if(@setting == :secret, do: @secret_form)}
        />
      <% end %>

      <.default_form
        :if={@setting == :default and is_list(@defaults)}
        application={@application}
        defaults={@defaults}
        back={Previews.template_path(@application, @templates, @template)}
        form={@default_form}
      />

      <.previews_head
        :if={
          @tab == :defaults and is_nil(@setting) and
            own_previews?(@defaults, @entries, @service_entries, @application.kind)
        }
        application={@application}
        templates={@templates}
        template={@template}
      />

      <.template_defaults
        :if={@tab == :defaults and is_nil(@setting) and is_list(@defaults) and @template}
        application={@application}
        defaults={@defaults}
        template={@template}
      />

      <.template_entries
        :if={(@tab == :defaults and is_nil(@setting) and @entries) && @template}
        application={@application}
        entries={@entries}
        template={@template}
        people={@entry_people}
        roles={@entry_roles}
        form={@entry_form}
      />

      <.service_entries
        :if={
          (@tab == :defaults and is_nil(@setting) and @service_entries) &&
            (@application.kind == :service or @template)
        }
        application={@application}
        entries={@service_entries}
        template={@template}
        templates={@service_entry_templates}
        sources={@service_entry_sources}
        form={@service_entry_form}
      />

      <.previews_limits
        :if={
          (@tab == :defaults and is_nil(@setting) and @template) &&
            own_previews?(@defaults, @entries, @service_entries, @application.kind)
        }
        secrets?={is_list(@defaults)}
        roles?={match?(%{entries?: true}, @entries)}
        people?={match?(%{people?: true}, @entries)}
        services?={own_services?(@service_entries, @application.kind)}
      />

      <.builds
        :if={@tab == :builds}
        application={@application}
        builds={@builds}
        refs={@build_refs}
        ref={@build_ref}
        targets={@build_targets}
        running={@builds_running}
        removable={@build_removable}
        removing={@removing}
        removal_refused={@removal_refused}
        by_hand?={@by_hand?}
      />

      <.roles
        :if={@tab == :versions and is_nil(@setting)}
        application={@application}
        streams={@streams}
        counts={@version_counts}
        bindings?={@bindings?}
      />
    </Layouts.app>
    """
  end

  # #2386: whether the reader sees what the application's own previews get on its Previews tab. On a
  # utility service's page, its service entries copy it into previews of other applications, and
  # list their environment templates themselves.
  defp own_previews?(defaults, entries, service_entries, kind),
    do: is_list(defaults) or entries != nil or own_services?(service_entries, kind)

  defp own_services?(service_entries, kind), do: is_list(service_entries) and kind != :service

  # The path above the title: the list of applications, and, on the page of an environment, the
  # application and its tab Environments.
  defp header_path(%{view: :environment, application: application}) do
    [
      {"Applications", ~p"/applications"},
      {application.name, ~p"/applications/#{application.name}"},
      {"Environments", ~p"/applications/#{application.name}?#{[tab: "environments"]}"}
    ]
  end

  defp header_path(_assigns), do: [{"Applications", ~p"/applications"}]

  # The switcher of the page of an environment: the others the reader may see, production first.
  defp switcher(%{application: application, tabs: tabs, environment: environment}) do
    item = fn environment ->
      %{
        id: environment.name,
        label: environment.name,
        to: ~p"/applications/#{application.name}?#{[environment: environment.name]}"
      }
    end

    %{
      sections:
        for(
          {kind, environments} <- environment_groups(tabs),
          do: {section_label(kind), Enum.map(environments, item)}
        ),
      current: environment.name,
      all: {"All environments", ~p"/applications/#{application.name}?#{[tab: "environments"]}"}
    }
  end

  defp section_label(:production), do: "Production"
  defp section_label(:ephemeral), do: "Ephemeral environments"

  defp within?(held, page, application) do
    {capability, :anywhere} = page.__authorize__()
    Authorize.permits?(held, {capability, :within_application}, application)
  end

  # The tabs that this LiveView shows move by a patch, and the others open their page. A tab
  # whose right the page has read again since it opened leaves with that right.
  defp tabs(tabs, %{application: application} = assigns) do
    page = ~p"/applications/#{application.name}"

    for tab <- tabs,
        still_theirs?(tab.id, assigns),
        do: Map.put(tab, :patch, hd(String.split(tab.to, "?")) == page)
  end

  defp still_theirs?("previews", assigns), do: templates_tab?(assigns)
  defp still_theirs?("builds", assigns), do: assigns.builds? or assigns.by_hand?
  defp still_theirs?(_tab, _assigns), do: true

  defp active_tab(%{view: :environment}), do: "environments"
  defp active_tab(%{view: :secrets}), do: "secrets"
  defp active_tab(%{tab: :builds}), do: "builds"
  defp active_tab(%{tab: :versions}), do: "access"
  defp active_tab(%{tab: :defaults}), do: "previews"
  defp active_tab(%{tab: :environments}), do: "environments"
  defp active_tab(_overview), do: "overview"

  # The environments, production first and the ephemeral environments after it.
  defp environment_groups(tabs) do
    for type <- [:production, :ephemeral],
        environments = Enum.filter(tabs, &(&1.type == type)),
        environments != [],
        do: {type, environments}
  end

  # What an environment is, under its name: production, or when an ephemeral one expires.
  defp environment_kind(%{type: :production}, application),
    do: "Production environment of #{application.name}"

  defp environment_kind(%{expires_at: %DateTime{} = at}, application),
    do:
      "Ephemeral environment of #{application.name}, expires " <>
        Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  defp environment_kind(_ephemeral, application),
    do: "Ephemeral environment of #{application.name}"

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    {held, socket} = Authorize.held(socket)

    # #1208: production first, apart from the ephemeral environments; each group by name.
    tabs = scope |> Deployments.visible_environments(application) |> by_kind()

    # D-65, and D-70: the sign-in section lists other applications' deployments there. Every move
    # in an environment, this application's included, is sent on its topic, once.
    :ok =
      if connected?(socket),
        do: subscribe(Enum.map(tabs, &{:environment, &1.id})),
        else: :ok

    {:ok,
     socket
     |> assign(:tabs, tabs)
     |> assign(:tab, nil)
     |> assign(:view, nil)
     |> assign(:places, [])
     |> assign(state: :pending, refresh: nil, asking: nil, hidden?: false)
     # The deployment of an image by hand, and the role bindings, are pages of their own, each
     # linked for whoever it lets in for this application, as the tabs link them.
     |> assign(:by_hand?, within?(held, EhosWeb.DeployLive, application))
     |> assign(:bindings?, within?(held, EhosWeb.BindingsLive, application))
     |> assign(:version_counts, %{versions: 0, environments: 0})
     |> assign(:environment, nil)
     |> assign(:history, nil)
     |> assign(:waiting, nil)
     |> assign(:graph?, false)
     |> assign(:description, nil)
     |> assign(:deploy?, false)
     |> assign(:approve?, false)
     |> assign(:sign_in, [])
     |> assign(:people, nil)
     |> assign(:mail, nil)
     |> assign(:service_agreements, [])
     |> assign(:secrets, nil)
     |> assign(templates: [], template: nil)
     |> assign(:secrets_manage?, false)
     |> assign(data_sessions: nil, data_people: %{}, data_every?: false, data_outside: nil)
     |> assign(:data_binding, nil)
     |> assign(:secret_form, empty_secret_form())
     |> assign(:default_form, empty_default_form())
     |> assign(:setting, nil)
     |> assign(:gathered, nil)
     # #2375: whether the Previews tab is the reader's, as EhosWeb.ObjectHooks answered it; what
     # it is made of is read when the tab is shown.
     |> assign(:previews?, Enum.any?(socket.assigns.object.tabs, &(&1.id == "previews")))
     |> assign(:defaults, nil)
     |> assign_entries_unread()
     |> assign_service_entries_unread()
     |> assign(:logs?, false)
     |> assign(:builds?, Builds.readable?(scope, application))
     |> assign(builds: [], build_refs: [], build_ref: nil, build_targets: :none)
     |> assign(:builds_running, %{})
     |> assign(build_removable: MapSet.new(), build_removable_of: nil)
     |> assign(removing: nil, removing_id: nil, removal_refused: nil)
     |> stream_configure(:past, dom_id: &past_id/1)
     |> stream(:past, [])
     # The roles overview is read when its tab opens; here only whether it is the reader's.
     |> assign(:register?, Deployments.application_overview?(scope, application))
     |> stream(:versions, [])
     |> stream(:environments, [])}
  end

  defp by_kind(environments), do: Enum.sort_by(environments, &{&1.type != :production, &1.name})

  defp subscribe(topics), do: Enum.each(topics, &(:ok = Deployments.subscribe(&1)))

  # EhosWeb.Authorize has let in a holder of ehos.application.register or ehos.application.deploy
  # within this application. The overview is for the first, and lists only the environments they
  # hold it in; a holder of the second alone sees the environments' tabs.
  defp load(socket) do
    case Deployments.application_overview(
           socket.assigns.current_scope,
           socket.assigns.application
         ) do
      {:ok, overview} ->
        socket
        |> assign(:register?, true)
        |> assign(:version_counts, %{
          versions: length(overview.versions),
          environments: length(overview.environments)
        })
        |> stream(:versions, overview.versions, reset: true)
        |> stream(:environments, overview.environments, reset: true)

      {:error, :forbidden} ->
        socket
        |> assign(:register?, false)
        |> assign(:version_counts, %{versions: 0, environments: 0})
        |> stream(:versions, [], reset: true)
        |> stream(:environments, [], reset: true)
    end
  end

  @impl true
  # D-223: the page of one environment, or the tab Secrets with that environment picked.
  def handle_params(%{"environment" => name} = params, _uri, socket) when is_binary(name) do
    view =
      if params["tab"] == "secrets" or params["set"] == "secret", do: :secrets, else: :environment

    case Enum.find(socket.assigns.tabs, &(&1.name == name)) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "You cannot see #{socket.assigns.application.name} in #{name}.")
         |> push_patch(to: ~p"/applications/#{socket.assigns.application.name}")}

      environment ->
        {:noreply,
         socket
         |> opened(view, environment)
         |> gather_tab(environment)
         |> setting(params)
         |> read_status()}
    end
  end

  # The tab Secrets opens on the first environment the reader may see.
  def handle_params(%{"tab" => "secrets"} = params, _uri, socket) do
    case socket.assigns.tabs do
      [first | _] ->
        {:noreply, socket |> opened(:secrets, first) |> gather_tab(first) |> setting(params)}

      [] ->
        {:noreply,
         assign(socket,
           tab: :secrets,
           view: :secrets,
           environment: nil,
           secrets: nil,
           setting: nil,
           logs?: false,
           gathered: nil
         )}
    end
  end

  def handle_params(%{"tab" => "environments"}, _uri, socket),
    do: {:noreply, socket |> unopened(:environments) |> assign(:places, read_places(socket))}

  # #767: the environment templates' tab, for whoever may manage the application's secrets, and
  # D-161, for whoever may set what a template gives it; read again each time it is shown, unless
  # an event just read it (#506). Anyone else goes to the page's own address.
  def handle_params(%{"tab" => "template-defaults"} = params, _uri, socket) do
    if templates_tab?(socket.assigns),
      do: {:noreply, defaults_tab(assign(socket, :view, nil), params)},
      else:
        {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}
  end

  def handle_params(%{"tab" => "builds"} = params, _uri, socket),
    do: {:noreply, builds_tab(assign(socket, :view, nil), params)}

  # #1208: the roles have an address of their own; for a holder of ehos.application.register, and
  # anyone else goes to the page's own address.
  def handle_params(%{"tab" => "roles"} = params, _uri, socket) do
    case socket.assigns do
      %{register?: true} ->
        {:noreply, roles_tab(assign(socket, :view, nil), params)}

      _not_theirs ->
        {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}
    end
  end

  # D-223: without a tab or an environment, the overview: where it runs, and the latest builds
  # for whoever may read them. A form's address names no tab, and is the overview's (#688).
  # #2375: the deployments in force are read once, for both.
  def handle_params(params, _uri, socket) do
    in_force = Deployments.in_force_by_environment(socket.assigns.application.id)

    socket =
      socket
      |> unopened(:overview)
      |> assign(:places, read_places(socket, in_force))
      |> read_latest_builds(in_force)

    {:noreply, unoffered(socket, is_binary(params["set"]))}
  end

  # What the page shows of one environment: the page of it, or its secrets.
  # The queue of events read for one environment's page is shown only on that page: another view
  # starts from no queue, so a read of another environment never shows here.
  defp opened(socket, view, %{id: id}) do
    case socket.assigns do
      %{environment: %{id: ^id}, view: ^view} -> socket
      _another -> assign(socket, view: view, state: :pending)
    end
  end

  # A tab of the application as a whole: no environment open, nor a form.
  defp unopened(socket, tab) do
    assign(socket,
      tab: tab,
      view: nil,
      environment: nil,
      logs?: false,
      setting: nil,
      gathered: nil
    )
  end

  # Each environment the reader may see, with the deployment in force there.
  defp read_places(%{assigns: %{application: application}} = socket),
    do: read_places(socket, Deployments.in_force_by_environment(application.id))

  defp read_places(%{assigns: %{tabs: tabs}}, in_force),
    do:
      for(
        environment <- tabs,
        do: %{environment: environment, deployment: in_force[environment.id]}
      )

  # The overview shows 5 builds, and links the Builds tab when there are more: 6 tell it.
  defp read_latest_builds(%{assigns: %{builds?: true}} = socket, in_force) do
    %{current_scope: scope, application: application} = socket.assigns

    case Builds.list(scope, application.name, commits: false, limit: 6) do
      {:ok, builds} ->
        socket
        |> assign(:builds, builds)
        |> assign(:builds_running, builds_running(socket, in_force))

      {:error, _not_theirs} ->
        assign(socket, builds?: false, builds: [])
    end
  end

  defp read_latest_builds(socket, _in_force), do: socket

  # D-206, D-216: the queue of events on the page of an environment, read from the cluster after
  # the page shows, and again every few seconds while it shows. One read at a time: a request or
  # a tick during a read of the same environment waits for the read after it. A read of another
  # environment, the one shown before, is stopped first, so at most one runs.
  defp read_status(
         %{assigns: %{view: :environment, environment: %{name: name}, asking: name}} = socket
       ),
       do: socket

  defp read_status(
         %{assigns: %{view: :environment, environment: %{name: name}}, redirected: nil} = socket
       ) do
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

  defp defaults_tab(socket, params) do
    socket =
      case socket.assigns.gathered do
        :defaults ->
          assign(socket, :gathered, nil)

        _other ->
          gathering(
            socket,
            &(&1 |> assign_defaults() |> assign_entries() |> assign_service_entries())
          )
      end

    # Read again, they may no longer be the person's to manage.
    if templates_tab?(socket.assigns) do
      templates = Previews.templates(socket.assigns.tabs)

      socket
      |> assign(tab: :defaults, environment: nil, logs?: false)
      |> assign(templates: templates, template: Previews.chosen(templates, params["template"]))
      |> setting(params)
    else
      back_to(socket, ~p"/applications/#{socket.assigns.application.name}")
    end
  end

  # After a change on the environment templates' tab, the page's own address when the tab is no
  # longer the reader's.
  defp tab_still_theirs(%{assigns: %{tab: :defaults}} = socket) do
    if templates_tab?(socket.assigns),
      do: socket,
      else: back_to(socket, ~p"/applications/#{socket.assigns.application.name}")
  end

  defp tab_still_theirs(socket), do: socket

  # Whether the reader may manage the application's secret defaults, set what an environment
  # template gives it, or read the service entries that name it or copy services for it (D-188):
  # as EhosWeb.ObjectHooks answered at mount, until the tab or a change on it reads them (#2375).
  defp templates_tab?(%{
         defaults: nil,
         entries_settable?: nil,
         service_entries?: nil,
         previews?: previews?
       }),
       do: previews?

  defp templates_tab?(%{
         defaults: defaults,
         entries_settable?: entries_settable?,
         service_entries?: service_entries?
       }),
       do: is_list(defaults) or entries_settable? == true or service_entries? == true

  # D-146: the builds, read again each time they are shown, for whoever may read them; anyone else
  # goes to the page's own address.
  defp builds_tab(socket, params) do
    %{current_scope: scope, application: application} = socket.assigns
    ref = if params["ref"] in [nil, ""], do: nil, else: params["ref"]

    # The listing first: a reader it refuses is recorded, as the API records them.
    # The commits each build stated before it are its promotion's to show, not the list's.
    with {:ok, builds} <- Builds.list(scope, application.name, ref: ref, commits: false),
         {:ok, refs} <- Builds.refs(scope, application.name) do
      socket
      |> assign(tab: :builds, environment: nil, logs?: false, setting: nil)
      |> assign(:builds, builds)
      |> assign(build_refs: refs, build_ref: ref)
      |> assign(:build_targets, build_targets(socket))
      |> assign(:builds_running, builds_running(socket))
      |> build_removable()
      |> assign(removing: nil, removing_id: nil, removal_refused: nil)
      # #688: a form's address is not the Builds tab's.
      |> unoffered(is_binary(params["set"]))
    else
      {:error, _not_theirs} ->
        socket
        |> assign(:builds?, false)
        |> push_patch(to: ~p"/applications/#{application.name}")
    end
  end

  defp roles_tab(socket, params) do
    socket
    |> versions()
    |> assign(tab: :versions, environment: nil, logs?: false)
    |> setting(params)
  end

  # #506: once a value is set, the tab is gathered again inside the event's guard, and the patch the
  # event asks for, which runs in the same message, does not gather it again outside: a crash there
  # would end the view with the event, value and all, as its crash report's last message.
  defp gather_tab(%{assigns: %{gathered: id}} = socket, %{id: id}),
    do: assign(socket, :gathered, nil)

  defp gather_tab(socket, environment), do: gathering(socket, &open_view(&1, environment))

  # The versions, read again when they are come back to, from an environment's tab or the
  # default's form, since what was streamed to them while they were not shown is gone; inside the
  # event's guard once a value is set, as above; read the first time they are shown, not by mount.
  defp versions(%{assigns: %{tab: :versions, setting: nil}} = socket), do: socket
  defp versions(socket), do: gathering(socket, &load/1)

  # Still in the message that set a value, what is gathered is gathered inside the guard too, as
  # when a binding removed meanwhile leads the patch elsewhere; the mark stays while another patch
  # follows in the same message.
  defp gathering(%{assigns: %{gathered: nil}} = socket, gather), do: gather.(socket)

  defp gathering(socket, gather) do
    {:noreply, socket} = guard_secret_event(socket, fn -> {:noreply, gather.(socket)} end)
    if socket.redirected, do: socket, else: assign(socket, :gathered, nil)
  end

  # `set` opens a secret's form in place of its environment's tab, or a template default's in
  # place of the template defaults' tab, for whoever may set it there, each time emptied.
  defp setting(socket, params) do
    setting =
      case {params["set"], socket.assigns} do
        {"secret", %{tab: tab, secrets_manage?: true}} when is_binary(tab) -> :secret
        {"default", %{tab: :defaults, defaults: [_ | _]}} -> :default
        _none -> nil
      end

    socket
    |> assign(:setting, setting)
    |> assign(:secret_form, empty_secret_form())
    |> assign(:default_form, empty_default_form(socket.assigns[:template]))
    |> unoffered(params["set"] && is_nil(setting))
  end

  # #688: a form's address, for someone it is not offered to, is its tab's; unless gathering the
  # tab already leads elsewhere. The tab was just gathered, so the patch does not gather it again
  # (#699).
  defp unoffered(%{redirected: nil, assigns: %{application: application}} = socket, true) do
    case socket.assigns do
      %{tab: tab, environment: %{} = environment} when is_binary(tab) ->
        back_to_tab(socket, environment)

      %{tab: :defaults, templates: templates, template: template} ->
        push_patch(socket, to: Previews.template_path(application, templates, template))

      %{tab: :versions} ->
        push_patch(socket, to: ~p"/applications/#{application.name}?#{[tab: "roles"]}")

      _none ->
        push_patch(socket, to: ~p"/applications/#{application.name}")
    end
  end

  defp unoffered(socket, _offered_or_redirected), do: socket

  # What the Builds tab offers for each build, read again; a typed removal open for an environment
  # no longer offered closes.
  defp builds_again(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    # The environments are read again too: one removed meanwhile is offered no more.
    socket =
      assign(socket, :tabs, scope |> Deployments.visible_environments(application) |> by_kind())

    socket =
      socket
      |> assign(:builds_running, builds_running(socket))
      |> assign(:build_removable_of, nil)
      |> build_removable()

    # The refusal under its field stays while the same removal stays open, of the environment the
    # tab showed: one made since under its name is not it (#1255).
    if still_offered?(socket),
      do: socket,
      else: assign(socket, removing: nil, removing_id: nil, removal_refused: nil)
  end

  defp still_offered?(%{assigns: %{removing: name, removing_id: id}} = socket),
    do: name != nil and offered_id(socket, name) == id

  # What the view open on the environment shows, read again: its secrets alone on the tab Secrets,
  # which reads nothing else (#2375), or all of it on its page.
  defp open_view(%{assigns: %{view: :secrets}} = socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    if Deployments.reads_history?(scope, application, environment),
      do:
        socket
        |> assign_secrets(application, environment)
        |> assign(tab: environment.id, environment: environment),
      else: no_longer_visible(socket, environment)
  end

  defp open_view(socket, environment), do: open_tab(socket, environment)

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
      |> assign_secrets(application, environment)
      |> assign(:data_binding, Ehos.Resources.used_binding(environment, application, "postgres"))
      |> assign_data_sessions(application, environment)
      |> assign(:tab, environment.id)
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
      {:error, :forbidden} -> no_longer_visible(socket, environment)
    end
  end

  # A binding removed since the page opened.
  defp no_longer_visible(%{assigns: %{application: application}} = socket, environment) do
    socket
    |> put_flash(:error, "You can no longer see #{application.name} in #{environment.name}.")
    |> assign(:tabs, Enum.reject(socket.assigns.tabs, &(&1.id == environment.id)))
    |> push_patch(to: ~p"/applications/#{application.name}")
  end

  # A crash here would put the event, value and all, in the process's crash report: an exception,
  # an exit (a pool's checkout that timed out) or a throw is told as the store's failure, and its
  # kind alone is logged.
  defp set_secret(scope, application, where, name, value),
    do: Deployments.set_secret_guarded(scope, application.name, where, name, value)

  # #506: a form that carries a secret's value is handled whole inside this guard. A crash in the
  # handler after the setting, gathering the tab again say, would end the LiveView with the event,
  # value and all, as its crash report's last message. Here it is logged by its kind and where it
  # was, and the view goes on with the socket it had, which rendered before and holds no value,
  # told to look before setting the value again. A crash rendering the new state comes after the
  # handler has returned, and is not covered: a template's bug, not a setting's.
  @doc false
  @spec guard_secret_event(Phoenix.LiveView.Socket.t(), (-> {:noreply,
                                                             Phoenix.LiveView.Socket.t()})) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  def guard_secret_event(socket, handle) do
    handle.()
  rescue
    # #1593: refused before anything was set; the page says why rather than crashing on it.
    refused in Ehos.Audit.NewerDatabase ->
      {:noreply, put_flash(socket, :error, Exception.message(refused))}

    exception ->
      Secrets.log_crash("A secret's form failed", exception, __STACKTRACE__)
      {:noreply, put_flash(socket, :error, @form_failed)}
  catch
    kind, _reason ->
      Secrets.log_crash("A secret's form failed", kind, __STACKTRACE__)
      {:noreply, put_flash(socket, :error, @form_failed)}
  end

  defp set_secret_event(params, environment, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    given = if is_map(params["secret"]), do: params["secret"], else: %{}
    name = given["name"]

    case set_secret(scope, application, {:environment, environment.name}, name, given["value"]) do
      {:ok, set} ->
        {:noreply,
         socket
         |> assign(:secret_form, empty_secret_form())
         |> put_flash(:info, set_said(name, "in #{environment.name}", set))
         |> open_view(environment)
         |> back_to_tab(environment)}

      # The form stays, with the reason under its field or in the flash, while the person may
      # still set there.
      {:error, reason} ->
        place = {:environment, environment.name}
        refusal = secret_refusal(reason, name, application.name, place)

        # The refusal first, so that a tab no longer open says so in its place.
        shown? = socket.assigns.setting == :secret and socket.assigns.secrets_manage?

        socket =
          socket
          |> refused_secret_form(:secret_form, {reason, refusal}, given, shown?)
          |> open_view(environment)
          |> marked_if_redirected()

        if socket.assigns.setting == :secret and socket.assigns.secrets_manage?,
          do: {:noreply, socket},
          else: {:noreply, left_secret_form(socket, environment)}
    end
  end

  defp set_default_event(params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    given = if is_map(params["default"]), do: params["default"], else: %{}
    {template, name} = {to_string(given["template"]), given["name"]}

    case set_secret(scope, application, {:template, template}, name, given["value"]) do
      {:ok, set} ->
        {:noreply,
         socket
         |> assign(:default_form, empty_default_form())
         |> put_flash(:info, set_said(name, "for environment template #{template}", set))
         |> assign(:template, template)
         |> assign_defaults()
         |> back_to_defaults()}

      # The form stays, with the reason under its field or in the flash, while there are defaults
      # the person may set.
      {:error, reason} ->
        refusal = secret_refusal(reason, name, application.name, {:template, template})

        socket = assign_defaults(socket)
        shown? = socket.assigns.setting == :default and match?([_ | _], socket.assigns.defaults)
        socket = refused_secret_form(socket, :default_form, {reason, refusal}, given, shown?)

        if shown?,
          do: {:noreply, socket},
          else: {:noreply, back_to_defaults(socket)}
    end
  end

  # From the default's form back to its tab, its defaults and entries read again here, inside the
  # event's guard (#506), and the patch told not to read them again. A crafted event from elsewhere
  # changes nothing shown.
  defp back_to_defaults(%{assigns: %{setting: :default, application: application}} = socket) do
    socket
    |> assign_defaults()
    |> assign_entries()
    |> assign(:gathered, :defaults)
    # The template set is named: another may have become the default meanwhile.
    |> back_to(
      ~p"/applications/#{application.name}?#{[tab: "template-defaults", template: socket.assigns.template]}"
    )
  end

  defp back_to_defaults(socket), do: socket

  # Where the form goes back to, unless gathering again already leads elsewhere.
  defp back_to(%{redirected: nil} = socket, to), do: push_patch(socket, to: to)
  defp back_to(socket, _to), do: socket

  # #699: a secret's form left on a refusal goes back to its tab's address, as when it is set.
  defp left_secret_form(%{assigns: %{setting: :secret}} = socket, environment),
    do: socket |> assign(:setting, nil) |> back_to_tab(environment)

  defp left_secret_form(socket, _environment), do: assign(socket, :setting, nil)

  # Back to a tab just gathered: the patch, in the same message, is told not to gather it again,
  # outside the event's guard (#506) and for nothing (#699). Where gathering it led elsewhere, what
  # that patch gathers is guarded instead.
  defp back_to_tab(%{redirected: nil} = socket, environment) do
    socket
    |> assign(:gathered, environment.id)
    |> push_patch(to: environment_address(socket, environment))
  end

  defp back_to_tab(socket, _environment), do: marked_if_redirected(socket)

  # The address of the environment as the page shows it: its page, or its secrets.
  defp environment_address(%{assigns: %{view: :secrets, application: application}}, environment),
    do: ~p"/applications/#{application.name}?#{[tab: "secrets", environment: environment.name]}"

  defp environment_address(%{assigns: %{application: application}}, environment),
    do: ~p"/applications/#{application.name}?#{[environment: environment.name]}"

  # A tab gathered again after a refusal that leads elsewhere: what the patch gathers is guarded.
  defp marked_if_redirected(%{redirected: nil} = socket), do: socket
  defp marked_if_redirected(socket), do: assign(socket, :gathered, :redirected)

  @impl true
  # D-65: a deployment moved, by the poller or a decision, this application's or, for the sign-in
  # section, another's there. Only the open tab shows it, and another's move only its sign-in
  # section.
  def handle_info({Deployments, :moved, deployment}, socket) do
    case socket.assigns do
      %{environment: %{id: id} = environment, application: %{id: application_id}}
      when id == deployment.environment_id and application_id == deployment.application_id ->
        {:noreply, open_view(socket, environment)}

      # The tab Secrets shows none of the sign-in section.
      %{environment: %{id: id} = environment, view: :environment}
      when id == deployment.environment_id ->
        {:noreply, sign_in_again(socket, environment)}

      # #1129: the Roles tab says which deployment is in force and whether it carries the roles.
      %{tab: :versions, setting: nil, application: %{id: application_id}}
      when application_id == deployment.application_id ->
        {:noreply, load(socket)}

      # D-223: what runs where, on the Overview and the Environments tab.
      %{tab: tab, view: nil, application: %{id: application_id}}
      when tab in [:overview, :environments] and application_id == deployment.application_id ->
        {:noreply, assign(socket, :places, read_places(socket))}

      # #1221: which build runs where, and so whether a build offers Deploy or Remove.
      %{tab: :builds, application: %{id: application_id}}
      when application_id == deployment.application_id ->
        {:noreply, builds_again(socket)}

      _other ->
        {:noreply, socket}
    end
  end

  # The queue of events read again while the page of the environment shows.
  # #2375: a page in a hidden tab reads nothing, and reads again when it is shown.
  def handle_info(:refresh, %{assigns: %{hidden?: true}} = socket),
    do: {:noreply, assign(socket, :refresh, nil)}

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

  # A binding removed since the tab opened is handled as open_tab/2 handles it. Another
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
  # #1221: the typed removal of an environment a build runs in, opened under the builds, for one
  # the reader may remove; the removal itself is decided again, as on the Environments page.
  def handle_event("choose_removal", %{"name" => name}, socket) when is_binary(name),
    do: {:noreply, EnvironmentRemoval.choose(socket, name, offered_id(socket, name))}

  # A crafted event, with no name or one that is not text, opens nothing.
  def handle_event(action, _params, socket) when action in ["choose_removal", "cancel_removal"],
    do: {:noreply, EnvironmentRemoval.cancel(socket)}

  # Only one this tab offers; its tab goes with it, so the page opens again on the builds.
  def handle_event("remove_environment", params, socket) do
    %{current_scope: scope, application: application, build_removable: offered} = socket.assigns

    # The environment whose confirmation opened, while the tab still offers it; never one made
    # since under its name (#1255).
    shown = EnvironmentRemoval.shown(socket, params)

    removed =
      if shown != nil and offered_id(socket, params) == shown,
        do: EnvironmentRemoval.remove(scope, params, &(&1.name in offered), shown),
        else: {:refused, EhosWeb.EnvironmentsLive.refusal(:not_found)}

    case removed do
      {:removed, removed} ->
        {:noreply,
         socket
         |> put_flash(:info, EhosWeb.EnvironmentsLive.removed(removed))
         |> push_navigate(to: ~p"/applications/#{application.name}?#{[tab: "builds"]}")}

      {:confirm, name, said} ->
        {:noreply, assign(socket, :removal_refused, {name, said})}

      # Who may remove what is asked again, for a right lost or an environment gone meanwhile.
      {:refused, said} ->
        {:noreply, socket |> put_flash(:error, said) |> builds_again()}
    end
  end

  # #2375: the tab hidden or shown, as the queue's hook tells it. A page shown again whose read
  # was skipped while hidden reads at once.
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

  def handle_event("filter_builds", params, socket) do
    query =
      case params["ref"] do
        ref when is_binary(ref) and ref != "" -> [tab: "builds", ref: ref]
        _every -> [tab: "builds"]
      end

    {:noreply,
     push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}?#{query}")}
  end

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

  # D-175: on a utility service's tab, an event can name any caller, or none; the decision checks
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

  # D-175: on an application's tab, the application's side of a service agreement for a utility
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

  # D-99: the value goes to OpenBao and is kept in no assign: the form is emptied whatever happens.
  def handle_event("set_secret", params, %{assigns: %{environment: %{} = environment}} = socket),
    do: guard_secret_event(socket, fn -> set_secret_event(params, environment, socket) end)

  def handle_event(
        "delete_secret",
        params,
        %{assigns: %{environment: %{} = environment}} = socket
      ) do
    %{current_scope: scope, application: application} = socket.assigns
    name = if is_binary(params["name"]), do: params["name"], else: ""

    socket =
      case Deployments.delete_secret(
             scope,
             application.name,
             {:environment, environment.name},
             name
           ) do
        {:ok, _secret} ->
          put_flash(
            socket,
            :info,
            "You deleted the secret #{name} in #{environment.name}, with all its versions."
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            secret_refusal(reason, name, application.name, {:environment, environment.name})
          )
      end

    {:noreply, open_view(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["set_secret", "delete_secret"],
    do: {:noreply, socket}

  # D-99: as an environment's secret is set, the value kept in no assign.
  def handle_event("set_default", params, socket),
    do: guard_secret_event(socket, fn -> set_default_event(params, socket) end)

  # D-161: what an environment template gives the application, set by whoever may.
  def handle_event(event, params, socket)
      when event in [
             "set_role_entry",
             "remove_role_entry",
             "agree_template_people",
             "withdraw_template_people"
           ],
      do:
        {:noreply,
         socket
         |> entry_event(event, params)
         |> assign_defaults()
         |> assign_service_entries()
         |> tab_still_theirs()}

  # D-188, D-190: a utility service's entries on environment templates, set and removed by whoever
  # may deploy it.
  def handle_event(event, params, socket)
      when event in ["set_service_entry", "remove_service_entry"],
      do: {:noreply, socket |> service_entry_event(event, params) |> tab_still_theirs()}

  def handle_event("delete_default", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    {template, name} = {to_string(params["template"]), to_string(params["name"])}

    socket =
      case Deployments.delete_secret(scope, application.name, {:template, template}, name) do
        {:ok, _secret} ->
          put_flash(
            socket,
            :info,
            "You deleted the secret #{name} for environment template #{template}, with all its versions."
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            secret_refusal(reason, name, application.name, {:template, template})
          )
      end

    {:noreply, assign_defaults(socket)}
  end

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

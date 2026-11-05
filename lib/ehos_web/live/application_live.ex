defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  One application: its roles, as the versions of its manifest in force in each environment (D-32);
  a tab for each environment, with what is deployed there (D-52, D-53); and a tab for its secrets
  for ephemeral environments, by environment template (D-98, D-99).

  The Roles tab says, for each environment, which version is in force, how it came there, and
  whether the deployment in force carries it; and, for each version, whether it is the latest,
  where it is in force and deployed, how it arrived, and what changed from the version before it
  (#1129). It has no action of its own: only a deployment puts a version in force, in production a
  promotion's (D-154). An environment that still keeps a version activated by hand before D-154 is
  marked, until its next deployment puts that deployment's version in force.

  The page opens to anyone who holds `ehos.application.register` or `ehos.application.deploy` within
  the application, on its Builds tab for whoever may read its builds (#1208); the tabs are Builds,
  Roles and Ephemeral secrets, then the environments: production first, apart from the ephemeral
  ones, each of which says when it expires. The Roles tab, `?tab=roles`, is for holders of the
  first, where they hold it; a version's roles open in a row of their own under it (#1209). The tab of its
  secrets for ephemeral environments, `?tab=template-defaults` (the address keeps the API's name for
  them, secret defaults; #1134), is for whoever may manage the application's secrets. An
  environment's tab, `?environment=<name>`, is for holders of either there: the deployment in force,
  with its image and manifest digests, its state and its address, then the deployments and refusals
  before it, with why each failed or was refused, and "Deploy" for a holder of
  `ehos.application.deploy` there. The open tab is read again when one of the application's
  deployments there moves (D-65).

  The Builds tab, `?tab=builds`, is for whoever may read the application's builds (D-146): the
  builds its CI registered, newest first, filtered by a ref GitHub's token named (`&ref=`), each
  with what the token named, linked, and what the run stated, as text; and, for a holder of
  `ehos.application.deploy` in one of the application's ephemeral environments, "Deploy to an
  ephemeral environment", which opens the deploy page for that build (`EhosWeb.DeployLive`). A build
  that runs in one of the application's ephemeral environments offers "Remove <environment>" in its
  place, to whoever may remove it, which opens the typed removal under the builds (#1221).

  An environment's tab also lists the other applications whose pages ask, by their deployment in
  force there, for credentials for this one, and those agreed to, with "Agree" and "Withdraw" for
  a holder of `ehos.application.deploy` there (D-64, D-70).
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  import EhosWeb.CapabilityComponents
  import EhosWeb.EnvironmentComponents, only: [remove_button: 1, removal: 1]
  import EhosWeb.SourceComponents

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml.Mail
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.DeploymentIdentities
  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Landscape
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.People.Agreements, as: PeopleAgreements
  alias Ehos.Secrets
  alias Ehos.SignIn.Agreements
  alias Ehos.Telemetry
  alias EhosWeb.EnvironmentRemoval
  alias EhosWeb.Forms

  @form_failed "The form failed after you sent it, so the page can show an old list. " <>
                 "Check the list before you set the value again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        {@application.name}
        <:subtitle>
          This page shows the roles of the application in each environment, and what is deployed
          there.
          <.docs_link path="architecture/operation/deployment-lifecycle.md">
            A deployment and its lifecycle
          </.docs_link>
        </:subtitle>
      </.header>

      <%!-- The application's own pages, the same on every tab. --%>
      <div id="application-links" class="flex flex-wrap items-center gap-x-4 gap-y-1">
        <%!-- D-105: production is reached by promotion, from its own page. --%>
        <.link
          id="application-promotions"
          navigate={~p"/applications/#{@application.name}/promotions"}
          class="inline-flex items-center gap-1 text-sm underline"
        >
          <.icon name="hero-arrow-up-circle" class="size-4" /> Candidates and promotions
        </.link>

        <%!-- D-110: the repositories whose GitHub Actions deploy its candidates. --%>
        <.link
          :if={@trusts?}
          id="application-deployment-trusts"
          navigate={~p"/applications/#{@application.name}/deployment-trusts"}
          class="inline-flex items-center gap-1 text-sm underline"
        >
          <.icon name="hero-cog-6-tooth" class="size-4" /> Trusted repositories
        </.link>
      </div>

      <%!-- #1208: Builds first, where trying a change starts; then production, apart from the
           ephemeral environments, each of which says when it expires. --%>
      <nav id="application-tabs" class="flex flex-wrap items-end gap-1 border-b border-line-faint">
        <%!-- D-146: what its CI registered, for whoever may read its builds. --%>
        <.tab
          :if={@builds?}
          id="tab-builds"
          patch={~p"/applications/#{@application.name}?#{[tab: "builds"]}"}
          active={@tab == :builds}
        >
          Builds
        </.tab>
        <.tab
          :if={@register?}
          id="tab-versions"
          patch={~p"/applications/#{@application.name}?#{[tab: "roles"]}"}
          active={@tab == :versions}
        >
          Roles
        </.tab>
        <%!-- #767: the application's secrets for ephemeral environments, for whoever manages them. --%>
        <.tab
          :if={is_list(@defaults)}
          id="tab-template-defaults"
          patch={~p"/applications/#{@application.name}?#{[tab: "template-defaults"]}"}
          active={@tab == :defaults}
        >
          Ephemeral secrets
        </.tab>
        <%= for {kind, environments} <- environment_groups(@tabs) do %>
          <span
            id={"environment-tabs-#{kind}"}
            aria-hidden="true"
            class="mx-2 mb-2 h-8 w-px self-end bg-line-soft"
          />
          <.tab
            :for={environment <- environments}
            id={"environment-tab-#{environment.name}"}
            patch={~p"/applications/#{@application.name}?#{[environment: environment.name]}"}
            active={@tab == environment.id}
            kind={environment.type}
          >
            <span class="block">{environment.name}</span>
            <span
              id={"environment-kind-#{environment.name}"}
              class="block font-mono text-[10px] uppercase tracking-[0.07em] text-fg-tertiary"
            >
              {tab_kind(environment)}
            </span>
          </.tab>
        <% end %>
      </nav>

      <div :if={is_binary(@tab)} class="flex flex-wrap items-center gap-4">
        <.link
          :if={@logs?}
          id="environment-logs"
          navigate={~p"/applications/#{@application.name}/logs?#{[environment: @environment.name]}"}
          class="inline-flex items-center gap-1 text-sm underline"
        >
          <.icon name="hero-queue-list" class="size-4" /> {@environment.name}'s logs
        </.link>

        <%!-- D-123 (#799): an environment whose tab shows is one whose landscape its reader may read;
        it opens at this application (#1079). --%>
        <.link
          id="environment-landscape"
          navigate={
            ~p"/landscape?#{[environment: @environment.name, application: @application.name]}"
          }
          class="inline-flex items-center gap-1 text-sm underline"
        >
          <.icon name="hero-share" class="size-4" /> {@environment.name}'s landscape
        </.link>
      </div>

      <%!-- #1079: why its box there is one nothing describes, and how a deployment describes it. --%>
      <p
        :if={is_binary(@tab) and @description == :none}
        id="environment-landscape-undescribed"
        class="text-sm text-fg-secondary"
      >
        The active deployment here sent no graph documents. The landscape shows the application as a
        box with no description. To describe it, deploy with <code>ehosctl deploy --graph</code> for
        each document that <code>mix eh_os_contract.graph --output-dir</code> writes. Or deploy a
        build that holds the documents.
      </p>
      <p
        :if={is_binary(@tab) and match?({:unread, _}, @description)}
        id="environment-landscape-undescribed"
        class="text-sm text-fg-secondary"
      >
        The active deployment here sent graph documents only of {unread_versions(@description)}.
        This installation does not read these versions. The landscape shows the application as a box
        with no description. The box gets a description when a deployment sends documents that this
        installation reads.
      </p>

      <p
        :if={not @register? and @tabs == [] and @tab not in [:defaults, :builds]}
        id="no-tabs"
        class="text-sm"
      >
        You can deploy this application, but there is no environment for it yet.
      </p>

      <.deployments
        :if={is_nil(@setting) and is_binary(@tab)}
        application={@application}
        environment={@environment}
        history={@history}
        streams={@streams}
        deploy?={@deploy?}
        graph?={@graph?}
      />

      <.sign_in_requests
        :if={is_nil(@setting) and is_binary(@tab) and @sign_in != []}
        application={@application}
        environment={@environment}
        requests={@sign_in}
        deploy?={@deploy?}
      />

      <.secrets
        :if={is_nil(@setting) and is_binary(@tab) and @secrets}
        application={@application}
        environment={@environment}
        secrets={@secrets}
        manage?={@secrets_manage?}
      />

      <.secret_form
        :if={@setting == :secret}
        application={@application}
        environment={@environment}
        form={@secret_form}
      />

      <.people_reading
        :if={is_nil(@setting) and is_binary(@tab) and @people}
        application={@application}
        environment={@environment}
        request={@people}
      />

      <.mail_sending
        :if={is_nil(@setting) and is_binary(@tab) and @mail}
        application={@application}
        environment={@environment}
        request={@mail}
      />

      <.default_form
        :if={@setting == :default and is_list(@defaults)}
        application={@application}
        defaults={@defaults}
        form={@default_form}
      />

      <.template_defaults
        :if={@tab == :defaults and is_nil(@setting)}
        application={@application}
        defaults={@defaults}
        environments={@tabs}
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
      />

      <div
        :if={@tab == :versions and is_nil(@setting)}
        id="versions-tab"
        class="space-y-8"
      >
        <p id="roles-explained" class="text-sm">
          A role is a set of capabilities that a person gets through a role binding. The roles of {@application.name} come from its application manifest. A deployment puts its manifest
          in force in its environment.
        </p>

        <.section id="roles-in-force" title="Roles in force in each environment">
          <:description>
            If a person gets a refusal, find the version in force in their environment. Then compare
            the capabilities of their role in that version with what the application asks for.
          </:description>
          <.table id="environments" rows={@streams.environments}>
            <:col :let={{_id, row}} label="Environment">
              <span class="whitespace-nowrap">
                {row.environment.name}
                <span class="text-fg-tertiary">({row.environment.type})</span>
              </span>
            </:col>
            <:col :let={{_id, row}} label="In force">
              <.in_force row={row} application={@application} />
            </:col>
            <:col :let={{_id, row}} label="Deployed">
              <.deployed row={row} application={@application} />
            </:col>
            <:empty>
              <span id="no-environments">
                No environments. An environment shows here when a person who manages environments
                creates it on the Environments page.
              </span>
            </:empty>
          </.table>
        </.section>

        <.section id="all-versions" title="All versions of the roles" explained="versions-explained">
          <:description>
            EHOS keeps each version that {@application.name} submitted, newest first. Each row
            shows what changed from the version before it.
          </:description>
          <.table id="versions" rows={@streams.versions}>
            <%!-- The digest is shortened as everywhere on the page; the whole of it is its title. --%>
            <:col :let={{_id, row}} label="Version">
              <span class="eh-record whitespace-nowrap" title={row.version.digest}>
                {short(row.version)}
              </span>
              <span class="mt-1 flex flex-wrap gap-1">
                <.badge :if={row.latest} class="version-latest">latest</.badge>
                <.badge :if={row.in_force_in != []} kind={:accent} class="version-in-force">
                  in force in {Enum.join(row.in_force_in, ", ")}
                </.badge>
                <.badge :if={row.deployed_in != []} class="version-deployed">
                  deployed in {Enum.join(row.deployed_in, ", ")}
                </.badge>
              </span>
            </:col>
            <:col :let={{_id, row}} label="Submitted">
              <span class="eh-record whitespace-nowrap">{at(row.version.inserted_at)}</span>
              <span class="version-arrived mt-1 block text-xs text-fg-tertiary">
                {arrived(row.arrived)}
              </span>
            </:col>
            <:col :let={{_id, row}} label="Changes">
              <.version_changes changes={row.changes} />
            </:col>
            <%!-- #1209: the roles open in a row of their own under the version, the table's width. --%>
            <:col :let={{id, row}} label="Roles">
              <.detail_toggle for={id}>{roles_count(row.roles)}</.detail_toggle>
            </:col>
            <:detail :let={{_id, row}}>
              <div class="all-roles space-y-1.5">
                <.role :for={role <- row.roles} role={role} folded />
                <p class="pt-1.5 text-xs text-fg-tertiary">Hosts outside the installation:</p>
                <.host_list hosts={row.egress} />
              </div>
            </:detail>
            <:empty>
              No versions. A version shows here when {@application.name} is deployed, or when a
              person submits its manifest with <code>ehosctl apps register</code>.
            </:empty>
          </.table>
        </.section>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :patch, :string, required: true
  attr :active, :boolean, required: true
  attr :kind, :atom, default: nil, doc: "an environment's type, for an environment's tab"
  slot :inner_block, required: true

  defp tab(assigns) do
    ~H"""
    <.link
      id={@id}
      patch={@patch}
      aria-current={@active && "page"}
      data-kind={@kind}
      class={[
        "-mb-px border-b-2 px-3 py-2 text-[13.5px] transition-colors duration-200 ease-eh",
        if(@active,
          do: "border-accent-border text-fg",
          else: "border-transparent text-fg-tertiary hover:text-fg-secondary"
        )
      ]}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  # The environments' tabs, production first and the ephemeral environments after it, each group
  # parted from what comes before it.
  defp environment_groups(tabs) do
    for type <- [:production, :ephemeral],
        environments = Enum.filter(tabs, &(&1.type == type)),
        environments != [],
        do: {type, environments}
  end

  # What an environment's tab says under its name: production, or when an ephemeral one expires.
  defp tab_kind(%{type: :production}), do: "production"

  defp tab_kind(%{expires_at: %DateTime{} = at}),
    do: "expires " <> Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  defp tab_kind(_ephemeral), do: "ephemeral"

  # #1129: the version in force in an environment, since when, and how it came there: with a
  # deployment, which a promotion may have decided, or activated by hand before D-154.
  attr :row, :map, required: true
  attr :application, :map, required: true

  defp in_force(%{row: %{in_force: nil}} = assigns) do
    ~H"""
    <span class="in-force">none</span>
    <span class="mt-1 block text-xs text-fg-tertiary">
      A deployment puts its roles in force here.
    </span>
    """
  end

  defp in_force(assigns) do
    ~H"""
    <span class="in-force eh-record whitespace-nowrap" title={@row.in_force.digest}>
      {short(@row.in_force)}
    </span>
    <span
      class="put-in-force mt-1 block text-xs text-fg-tertiary"
      data-how={@row.put_in_force.how}
    >
      <%= case @row.put_in_force do %>
        <% %{how: :activation} = put -> %>
          Activated by hand{by(put.by)} on {at(put.at)}. The next deployment puts its own
          version in force.
        <% %{how: :deployment, deployment: %{} = deployment} = put -> %>
          With <.link
            patch={~p"/applications/#{@application.name}?#{[environment: @row.environment.name]}"}
            class="underline"
          >
            deployment {String.slice(deployment.id, 0, 8)}
          </.link>{if deployment.promotion,
            do: ", from a promotion"}{by(put.by)}, on {at(put.at)}.
        <% put -> %>
          Put in force{by(put.by)} on {at(put.at)}.
      <% end %>
    </span>
    """
  end

  # #1129: whether the deployment in force carries the version in force. When it does not, the
  # roles in force and the running code may disagree.
  attr :row, :map, required: true
  attr :application, :map, required: true

  defp deployed(%{row: %{deployed: nil}} = assigns) do
    ~H"""
    <span class="deployed" data-match="none">Nothing is deployed.</span>
    """
  end

  defp deployed(assigns) do
    assigns =
      assign(
        assigns,
        :match?,
        assigns.row.in_force != nil and
          assigns.row.in_force.id == assigns.row.deployed.manifest_version_id
      )

    ~H"""
    <span class="deployed block" data-match={to_string(@match?)}>
      <.badge :if={@match?}>same version</.badge>
      <.badge :if={not @match?} kind={:error}>other version</.badge>
      <span class="mt-1 block text-xs text-fg-tertiary">
        <.link
          patch={~p"/applications/#{@application.name}?#{[environment: @row.environment.name]}"}
          class="underline"
        >
          Deployment {String.slice(@row.deployed.id, 0, 8)}
        </.link>
        carries <span class="eh-record" title={@row.deployed.manifest_digest}>{short_digest(@row.deployed.manifest_digest)}</span>.
        <%= if not @match? do %>
          The roles in force and the running code can disagree.
        <% end %>
      </span>
    </span>
    """
  end

  # #1129: what a version changed from the one before it, as `Ehos.Applications.diff/2` finds it.
  attr :changes, :map, required: true

  defp version_changes(%{changes: nil} = assigns) do
    ~H"""
    <span class="version-changes" data-first>The first version.</span>
    """
  end

  defp version_changes(assigns) do
    ~H"""
    <ul class="version-changes space-y-1">
      <li :if={@changes.capabilities_added != []} class="capabilities-added">
        Capabilities added: {length(@changes.capabilities_added)}
      </li>
      <li :if={@changes.capabilities_removed != []} class="capabilities-removed">
        Capabilities removed: {length(@changes.capabilities_removed)}
      </li>
      <li :if={@changes.roles_added != []} class="roles-added">
        Roles added:
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(@changes.roles_added, ", ")}</span>
      </li>
      <li :if={@changes.roles_removed != []} class="roles-removed">
        Roles removed:
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(@changes.roles_removed, ", ")}</span>
      </li>
      <li :for={{role, names} <- @changes.roles_grown} class="role-grown" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span> gains {capabilities_count(names)}
      </li>
      <li :for={{role, names} <- @changes.roles_shrunk} class="role-shrunk" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span> loses {capabilities_count(names)}
      </li>
      <li :for={{role, granted} <- @changes.grants_widened} class="grant-widened" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span>
        may now grant <span class="font-mono text-[12.5px] text-fg">{Enum.join(granted, ", ")}</span>
      </li>
      <li :for={{role, granted} <- @changes.grants_narrowed} class="grant-narrowed" data-role={role}>
        <span class="font-mono text-[12.5px] text-fg">{role}</span>
        may no longer grant
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(granted, ", ")}</span>
      </li>
      <li :if={@changes.egress_added != []} class="egress-added">
        Hosts added: <.host_list hosts={@changes.egress_added} />
      </li>
      <li :if={@changes.egress_removed != []} class="egress-removed">
        Hosts removed: <.host_list hosts={@changes.egress_removed} />
      </li>
      <li :if={Enum.all?(@changes, fn {_key, changed} -> changed == [] end)} class="unchanged">
        This version adds or removes no role, capability, grant rule or host outside the
        installation. No role gains or loses a capability. A label, a kind or the principals of a
        capability can still change. <code>ehosctl apps review</code> shows these changes.
      </li>
    </ul>
    """
  end

  defp capabilities_count([_one]), do: "1 capability"
  defp capabilities_count(names), do: "#{length(names)} capabilities"

  defp roles_count([_one]), do: "1 role"
  defp roles_count(roles), do: "#{length(roles)} roles"

  defp by(nil), do: ""
  defp by(label), do: " by #{label}"

  defp arrived(%{how: :deployment, environment: nil}), do: "With a deployment."

  defp arrived(%{how: :deployment, environment: environment, by: by}),
    do: "With a deployment to #{environment}#{by(by)}."

  defp arrived(%{how: :submitted, by: by}), do: "Submitted on its own#{by(by)}."

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :history, :map, required: true
  attr :streams, :map, required: true
  attr :deploy?, :boolean, required: true
  attr :graph?, :boolean, default: false

  defp deployments(assigns) do
    ~H"""
    <div id="deployments" class="space-y-6">
      <.section
        id="in-force"
        title={"In force in #{@environment.name}"}
        explained="in-force-explained"
      >
        <:description>
          This section shows the deployment of {@application.name} that is in force in {@environment.name}, and its state. The deployment in force runs there, or EHOS starts it.
          <%= if @environment.type == :production do %>
            <%!-- D-105: production is reached only by promoting a candidate. --%>
            In production, only a promotion deploys a new image. First, a person deploys the image
            to an ephemeral environment. Then a person approves the promotion on the page
            Candidates and promotions, linked above. The promotion also puts the roles of the
            candidate in force.
          <% end %>
        </:description>
        <:actions>
          <.button
            :if={@deploy? and @environment.type != :production}
            id="deploy"
            variant="primary"
            navigate={~p"/deploy?#{[environment: @environment.name]}"}
          >
            Deploy
          </.button>
        </:actions>

        <.list :if={@history.in_force}>
          <:item title="Image">
            <span id="in-force-image" class="font-mono text-xs break-all">
              {@history.in_force.deployment.image}
            </span>
          </:item>
          <:item title="Manifest">
            <span id="in-force-manifest" class="font-mono text-xs break-all">
              {@history.in_force.deployment.manifest_digest}
            </span>
          </:item>
          <%!-- D-129: where it came from, beside the digest; nothing is decided on it. --%>
          <:item
            :if={origin?(@history.in_force.deployment)}
            title="Came from"
          >
            <.origin
              id="in-force-source"
              deployment={@history.in_force.deployment}
              by={@history.in_force.by}
            />
          </:item>
          <:item title="State">
            <.state id="in-force-state" state={@history.in_force.deployment.state} />
          </:item>
          <%!-- D-134 (#890): what it declares, drawn from the graph documents it carried. --%>
          <:item :if={@graph?} title="Contracts">
            <.link
              id="in-force-graph"
              navigate={
                ~p"/applications/#{@application.name}/deployments/#{@history.in_force.deployment.id}/graph"
              }
              class="text-accent-ink"
            >
              Its contracts, commands, events and queries
            </.link>
          </:item>
          <%!-- D-105, #802: the promotion that brought it to production. --%>
          <:item :if={@history.in_force.deployment.promotion} title="Promotion">
            <.link
              id="in-force-promotion"
              navigate={
                ~p"/applications/#{@application.name}/promotions/#{@history.in_force.deployment.promotion.id}"
              }
              class="text-accent-ink"
            >
              The promotion that brought it
            </.link>
          </:item>
          <:item title="Address">
            <span id="in-force-addresses">
              <span :if={@history.addresses == []} id="no-address">
                None. The application has no public address here.
              </span>
              <a
                :for={{address, index} <- Enum.with_index(@history.addresses)}
                id={"in-force-address-#{index}"}
                href={address}
                class="block font-mono text-xs text-accent-ink break-all"
              >
                {address}
              </a>
            </span>
          </:item>
          <:item title="Deployed">
            <span class="flex flex-wrap gap-x-2">
              <span class="eh-record">{at(@history.in_force.at)}</span>
              <span :if={@history.in_force.by} class="text-fg-tertiary">
                by {@history.in_force.by}
              </span>
            </span>
          </:item>
        </.list>

        <p :if={is_nil(@history.in_force)} id="no-deployment" class="text-sm">
          Nothing of {@application.name} is deployed in {@environment.name}.
        </p>
      </.section>

      <.section id="before" title="Before">
        <:description>
          This list shows the other deployments of {@application.name} to {@environment.name},
          newest first. It also shows the deployments that EHOS refused before they ran. The list
          keeps the latest {Deployments.history_limit()} deployments and the latest {Deployments.history_limit()} refusals. Each row shows the state of the deployment, for
          example superseded, failed or refused. Each row names the next deployment and what it
          changed: the image, the manifest or the versions of secrets. A new value of a secret
          makes a new deployment with new versions of secrets. In production, a row also links the
          promotion that brought the deployment.
        </:description>

        <.table id="past-deployments" rows={@streams.past}>
          <:col :let={{_id, past}} label="When">
            <span class="eh-record whitespace-nowrap">{at(past.at)}</span>
          </:col>
          <:col :let={{id, past}} label="Image">
            <span class="font-mono text-xs" title={image(past)}>{short_image(image(past))}</span>
            <.origin
              :if={past.kind != :refused}
              id={"#{id}-source"}
              deployment={past.deployment}
              by={past.by}
            />
          </:col>
          <:col :let={{id, past}} label="Outcome">
            <%= if past.kind == :refused do %>
              <.badge kind={:error}>refused</.badge>
              <span id={"#{id}-why"} class="mt-1 block">{past.why}</span>
            <% else %>
              <.state id={"#{id}-state"} state={past.deployment.state} />
              <span :if={past.deployment.failure} id={"#{id}-failure"} class="mt-1 block break-words">
                {past.deployment.failure}
              </span>
              <%!-- #802: what came next, and what it changed. --%>
              <span :if={past.next} id={"#{id}-next"} class="mt-1 block">
                {followed(past)}
                <a
                  href={"#" <> next_anchor(past.next, @history.in_force)}
                  class="text-accent-ink"
                >{next_name(past.next, @history.in_force)}</a>{next_rest(past.next)}
              </span>
              <.link
                :if={past.deployment.promotion}
                id={"#{id}-promotion"}
                navigate={
                  ~p"/applications/#{@application.name}/promotions/#{past.deployment.promotion.id}"
                }
                class="mt-1 block text-accent-ink"
              >
                The promotion that brought it
              </.link>
            <% end %>
          </:col>
          <:col :let={{_id, past}} label="By">{past.by}</:col>
          <:empty>
            <span id="no-past-deployments">
              No other deployments. A deployment shows here when a later deployment replaces it,
              when it fails, or when EHOS refuses it.
            </span>
          </:empty>
        </.table>
      </.section>
    </div>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :requests, :list, required: true
  attr :deploy?, :boolean, required: true

  # D-70: an agreement is given only to a workload that asks, and listed until it is withdrawn.
  defp sign_in_requests(assigns) do
    ~H"""
    <.section id="sign-in-requests" title="Sign-in">
      <:description>
        The pages of these applications ask for credentials for {@application.name} in {@environment.name}. A page gets credentials only after a person who can deploy {@application.name} here agrees. With the credentials, the page acts in {@application.name} with the roles of the person who signs in.
      </:description>

      <.table id="sign-in-clients" rows={@requests} row_id={&"sign-in-client-#{&1.client}"}>
        <:col :let={request} label="Pages of">
          <span class="font-mono">{request.client}</span>
        </:col>
        <:col :let={request} label="Agreement">
          <%= cond do %>
            <% request.agreement && request.asks -> %>
              <.badge kind={:accent}>agreed</.badge>
            <% request.agreement -> %>
              <.badge kind={:neutral}>agreed, no longer asked</.badge>
            <% true -> %>
              <.badge kind={:neutral}>asks</.badge>
          <% end %>
          <span :if={request.agreement} class="mt-1 block text-fg-tertiary">
            {at(request.agreement.inserted_at)}{if request.by, do: " by #{request.by}"}
          </span>
        </:col>
        <:col :let={request} :if={@deploy?} label="">
          <.button
            :if={is_nil(request.agreement)}
            id={"agree-#{request.client}"}
            phx-click="agree"
            phx-value-client={request.client}
          >
            Agree to request
          </.button>
          <.button
            :if={request.agreement}
            id={"withdraw-#{request.client}"}
            phx-click="withdraw"
            phx-value-client={request.client}
          >
            Withdraw agreement
          </.button>
        </:col>
      </.table>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :secrets, :list, required: true
  attr :manage?, :boolean, required: true

  # D-99, D-103: what is set, and by whom, never a value; a value is set on a form of its own.
  defp secrets(assigns) do
    ~H"""
    <.section id="secrets" title="Secrets">
      <:description>
        This list shows the secrets that {@application.name} gets in {@environment.name}. EHOS does not show the value of a secret. The list shows the version of each secret, who set it, and when.
        If you set a new value, EHOS restarts the deployments in force here that use the secret
        without a pinned version.{if(@environment.type == :production,
          do: " No promotion is necessary, because the image stays the same.",
          else: ""
        )} You cannot delete a secret while a deployment that is in force, or about to be, uses it.
      </:description>
      <:actions>
        <.button
          :if={@manage?}
          id="new-secret"
          class="btn btn-secondary btn-sm"
          patch={
            ~p"/applications/#{@application.name}?#{[environment: @environment.name, set: "secret"]}"
          }
        >
          Set a secret
        </.button>
      </:actions>

      <p :if={@secrets == []} id="no-secrets" class="text-sm text-fg-tertiary">
        No secrets. A secret shows here when a person who manages the secrets of {@application.name} sets one in {@environment.name}.
      </p>

      <.table :if={@secrets != []} id="secrets-list" rows={@secrets} row_id={&"secret-#{&1.name}"}>
        <:col :let={secret} label="Name"><span class="font-mono">{secret.name}</span></:col>
        <:col :let={secret} label="Version">{secret.version}</:col>
        <:col :let={secret} label="Set">
          {set_when(secret)}
        </:col>
        <:col :let={secret} :if={@manage?} label="">
          <.button
            id={"delete-secret-#{secret.name}"}
            variant="danger"
            phx-click="delete_secret"
            phx-value-name={secret.name}
            data-confirm={"Delete the secret #{secret.name} in #{@environment.name}, with all its versions? EHOS refuses this while a deployment that is in force, or about to be, uses the secret. You cannot undo this."}
          >
            Delete secret
          </.button>
        </:col>
      </.table>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :form, :any, required: true

  # D-99: the form sends a value once, and is emptied whatever happens.
  defp secret_form(assigns) do
    ~H"""
    <.section id="secret-setting" title={"Set a secret in #{@environment.name}"}>
      <:description>
        EHOS keeps each new value as a new version of the secret. Deployments that use the secret without a pinned version restart with the new version. EHOS does not show the value again.
        <.link
          id="back-to-secrets"
          patch={~p"/applications/#{@application.name}?#{[environment: @environment.name]}"}
          class="underline"
        >
          Back to {@environment.name}
        </.link>
      </:description>
      <.form for={@form} id="secret-form" phx-submit="set_secret">
        <.input field={@form[:name]} type="text" label="Name" autocomplete="off" />
        <.input field={@form[:value]} type="password" label="Value" autocomplete="new-password" />
        <.button variant="primary" id="set-secret" type="submit">Set secret</.button>
      </.form>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :builds, :list, required: true
  attr :refs, :list, required: true
  attr :ref, :string, default: nil
  attr :targets, :any, required: true, doc: "where a build may be deployed, or `:none`"
  attr :running, :map, required: true, doc: "the ephemeral environments each build runs in"
  attr :removable, :any, required: true, doc: "the names of those the reader may remove"
  attr :removing, :string, default: nil, doc: "the one whose typed removal is open"
  attr :removal_refused, :any, default: nil, doc: "why the name typed for it was refused"

  # D-146: the builds its CI registered, the newest first, and the one ref they are filtered by.
  defp builds(assigns) do
    ~H"""
    <.section id="builds" title="Builds">
      <:description>
        A build is an image of {@application.name} that its pipeline, or a person, registered with
        EHOS before anyone deploys it. This list shows each build, newest first. If the pipeline
        registered the build, GitHub confirms its repository, ref, commit and run. The title, the
        author and the time of the commit come from the pipeline or the person, and EHOS does not
        check them. To try a build, deploy it to an ephemeral environment. The deployment is then a
        candidate, which a person may promote to production.
      </:description>
      <.form
        :if={@refs != []}
        for={to_form(%{"ref" => @ref || ""})}
        id="builds-filter"
        phx-change="filter_builds"
      >
        <.input
          type="select"
          name="ref"
          label="Ref"
          value={@ref || ""}
          options={[{"All refs", ""} | Enum.map(@refs, &{visible(&1), &1})]}
        />
      </.form>
      <.table id="builds-list" rows={@builds} row_id={&"build-#{&1.id}"} align="middle">
        <:col :let={build} label="Build">
          <.build id={"build-source-#{build.id}"} build={build} />
          <span class="block font-mono text-xs text-fg-tertiary">{short_image(build.image)}</span>
        </:col>
        <%!-- D-156: where it runs, so a person sees what holds each ephemeral environment. --%>
        <:col :let={build} label="Runs in">
          <span id={"build-running-#{build.id}"} class="block">
            <.link
              :for={name <- Map.get(@running, build.id, [])}
              navigate={~p"/applications/#{@application.name}?#{[environment: name]}"}
              class="block font-mono underline"
            >
              {name}
            </.link>
          </span>
        </:col>
        <:col :let={build} label="Registered">
          <span class="eh-record whitespace-nowrap">{at(build.registered_at)}</span>
          <span :if={build.registered_by_person} class="block text-xs text-fg-secondary">
            by {build.registered_by_person.email}
          </span>
        </:col>
        <%!-- The decision is made on the deploy page, which asks where and previews it first. A
             build that runs in an ephemeral environment offers to remove it instead (#1221). --%>
        <:action :let={build} :if={@targets != :none or MapSet.size(@removable) > 0}>
          <%= case Enum.filter(Map.get(@running, build.id, []), &MapSet.member?(@removable, &1)) do %>
            <% [] -> %>
              <.link
                :if={@targets != :none}
                id={"deploy-build-#{build.id}"}
                navigate={~p"/deploy?#{[application: @application.name, build: build.id]}"}
                class="btn btn-secondary whitespace-nowrap"
              >
                Deploy to an ephemeral environment
              </.link>
            <% running -> %>
              <div class="flex flex-col items-end gap-2">
                <.remove_button
                  :for={name <- running}
                  id={"remove-build-#{build.id}-#{name}"}
                  name={name}
                  label={"Remove #{name}"}
                />
              </div>
          <% end %>
        </:action>
        <:empty>
          <span id="no-builds">
            <%= cond do %>
              <% @ref && @refs != [] -> %>
                No builds from {visible(@ref)}. Select another ref, or All refs.
              <% @ref -> %>
                No builds from {visible(@ref)}.
              <% true -> %>
                No builds. A build shows here when the pipeline of {@application.name}, or a person, registers an image.
            <% end %>
          </span>
        </:empty>
      </.table>
      <.removal
        :if={@removing}
        id="removing"
        name={@removing}
        refused={EhosWeb.EnvironmentsLive.refused_name(@removal_refused, @removing)}
      />
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :defaults, :list, required: true
  attr :environments, :list, required: true

  # D-98, D-99: what an ephemeral environment made from each environment template resolves a secret
  # to when it has no value of its own; for whoever manages the application's secrets, never a
  # value. #1134: each environment template names the ephemeral environments made from it that the
  # page already has a tab for, and no other.
  defp template_defaults(assigns) do
    ~H"""
    <.section id="template-defaults" title="Secrets for ephemeral environments">
      <:description>
        Each environment template below can have values for the secrets of {@application.name}. An ephemeral environment made from that environment template gets these values, if it has no value of its own. Production never gets them.
        If you set a new value, EHOS restarts the deployments in force in those ephemeral
        environments that use the secret without a pinned version. You cannot delete a value while a
        deployment that is in force, or about to be, uses it.
      </:description>
      <:actions>
        <.button
          :if={@defaults != []}
          id="new-default"
          class="btn btn-secondary btn-sm"
          patch={~p"/applications/#{@application.name}?#{[tab: "template-defaults", set: "default"]}"}
        >
          Set a secret
        </.button>
      </:actions>

      <p :if={@defaults == []} id="no-template-defaults" class="text-sm text-fg-tertiary">
        This installation has no environment template. A person who manages environments makes one on the Environment templates page.
      </p>

      <div
        :for={%{template: template, template_id: template_id, secrets: secrets} <- @defaults}
        id={"defaults-#{template}"}
        class="space-y-2"
      >
        <h3 class="text-sm font-medium">
          Environment template <span class="font-mono">{template}</span>
        </h3>
        <p id={"template-environments-#{template}"} class="text-sm text-fg-secondary">
          <%= case made_from(@environments, template_id) do %>
            <% [] -> %>
              No ephemeral environment that you can open is made from it.
            <% made -> %>
              Ephemeral environments made from it:
              <.link
                :for={environment <- made}
                patch={~p"/applications/#{@application.name}?#{[environment: environment.name]}"}
                class="ml-2 whitespace-nowrap font-mono underline"
              >
                {environment.name}
              </.link>
          <% end %>
        </p>
        <p :if={secrets == []} id={"no-defaults-#{template}"} class="text-sm text-fg-tertiary">
          No secret of {@application.name} has a value for this environment template.
        </p>
        <.table
          :if={secrets != []}
          id={"defaults-list-#{template}"}
          rows={secrets}
          row_id={&"default-#{template}-#{&1.name}"}
        >
          <:col :let={secret} label="Secret"><span class="font-mono">{secret.name}</span></:col>
          <:col :let={secret} label="Version">{secret.version}</:col>
          <:col :let={secret} label="Last set">{set_when(secret)}</:col>
          <:col :let={secret} label="">
            <.button
              id={"delete-default-#{template}-#{secret.name}"}
              variant="danger"
              phx-click="delete_default"
              phx-value-template={template}
              phx-value-name={secret.name}
              data-confirm={"Delete the secret #{secret.name} for environment template #{template}, with all its versions? Ephemeral environments made from #{template} no longer get this value. You cannot undo this."}
            >
              Delete secret
            </.button>
          </:col>
        </.table>
      </div>
    </.section>
    """
  end

  # The ephemeral environments among the page's tabs made from an environment template.
  defp made_from(environments, template_id),
    do: Enum.filter(environments, &(&1.type == :ephemeral and &1.template_id == template_id))

  attr :application, :map, required: true
  attr :defaults, :list, required: true
  attr :form, :any, required: true

  # D-98, D-99: as an environment's secret is set, the value sent once and the form emptied.
  defp default_form(assigns) do
    ~H"""
    <.section id="default-setting" title="Set a secret for an environment template">
      <:description>
        An ephemeral environment made from the environment template gets this value, if it has no value of its own. Production never gets it. Nobody can read the value back after you set it.
        <.link
          id="back-to-defaults"
          patch={~p"/applications/#{@application.name}?#{[tab: "template-defaults"]}"}
          class="underline"
        >
          Back to the secrets for ephemeral environments
        </.link>
      </:description>
      <.form for={@form} id="default-form" phx-submit="set_default">
        <.input
          field={@form[:template]}
          type="select"
          label="Environment template"
          options={Enum.map(@defaults, & &1.template)}
        />
        <.input field={@form[:name]} type="text" label="Secret name" autocomplete="off" />
        <.input field={@form[:value]} type="password" label="Value" autocomplete="new-password" />
        <.button variant="primary" id="set-default" type="submit">Set secret</.button>
      </.form>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :request, :map, required: true

  # D-81: the request and its state; a people manager agrees on the people page, not here.
  defp people_reading(assigns) do
    ~H"""
    <.section id="people-reading" title="People" explained="people-reading-why">
      <:description>
        <%= if @request.asks do %>
          {@application.name} asks to read the company's people in {@environment.name}. It reads them only after a person who manages people agrees on the People page. It stops when its deployment here no longer asks.
        <% else %>
          {@application.name} no longer asks to read the company's people in {@environment.name}, so it reads none. The agreement stays for a later deployment that asks again. A person who manages people can withdraw it on the People page.
        <% end %>
      </:description>
      <p id="people-reading-state" class="text-sm">
        <%= cond do %>
          <% @request.agreement && @request.asks -> %>
            <.badge kind={:accent}>agreed</.badge>
          <% @request.agreement -> %>
            <.badge kind={:neutral}>agreed, no longer asked</.badge>
          <% true -> %>
            <.badge kind={:neutral}>asks, not agreed</.badge>
        <% end %>
        <span :if={@request.agreement} class="text-fg-tertiary">
          {at(@request.agreement.inserted_at)}{if @request.by, do: " by #{@request.by}"}
        </span>
      </p>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :request, :map, required: true

  # D-140: the request and its state; someone who holds ehos.mail.manage agrees on the Installation
  # page, not here.
  defp mail_sending(assigns) do
    ~H"""
    <.section id="mail-sending" title="Mail" explained="mail-sending-why">
      <:description>
        <%= if @request.asks do %>
          {@application.name} asks to {Mail.asked(struct!(Mail, @request.asks))} in {@environment.name}. A person who manages mail agrees on the Installation page. Through EHOS, {@application.name} sends only what that mail agreement allows, and only while its deployment here asks.
        <% else %>
          {@application.name} no longer asks to send mail in {@environment.name}, so it sends no mail through EHOS. The mail agreement stays for a later deployment that asks again. A person who manages mail can withdraw it on the Installation page.
        <% end %>
      </:description>
      <p id="mail-sending-state" class="text-sm">
        <%= if @request.agreement do %>
          <.badge kind={:accent}>agreed: {@request.agreement.level}</.badge>
          <span class="text-fg-tertiary">
            {at(@request.agreement.updated_at)}{if @request.by, do: " by #{@request.by}"}
          </span>
        <% else %>
          <.badge kind={:neutral}>asks, not agreed</.badge>
        <% end %>
      </p>
    </.section>
    """
  end

  attr :id, :string, required: true
  attr :state, :atom, required: true

  # D-53's states; one that failed is the error colour, and active the one a reader looks for.
  defp state(assigns) do
    ~H"""
    <.badge
      id={@id}
      kind={
        case @state do
          :active -> :accent
          :failed -> :error
          _other -> :neutral
        end
      }
    >
      {@state}
    </.badge>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope, application: application} = socket.assigns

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
     |> assign(:environment, nil)
     |> assign(:history, nil)
     |> assign(:graph?, false)
     |> assign(:description, nil)
     |> assign(:deploy?, false)
     |> assign(:sign_in, [])
     |> assign(:people, nil)
     |> assign(:mail, nil)
     |> assign(:secrets, nil)
     |> assign(:secrets_manage?, false)
     |> assign(:secret_form, empty_secret_form())
     |> assign(:default_form, empty_default_form())
     |> assign(:setting, nil)
     |> assign(:gathered, nil)
     |> assign_defaults()
     |> assign(:logs?, false)
     |> assign(:trusts?, DeploymentIdentities.listable?(scope, application))
     |> assign(:builds?, Builds.readable?(scope, application))
     |> assign(builds: [], build_refs: [], build_ref: nil, build_targets: :none)
     |> assign(:builds_running, %{})
     |> assign(build_removable: MapSet.new(), build_removable_of: nil)
     |> assign(removing: nil, removing_id: nil, removal_refused: nil)
     |> stream_configure(:past, dom_id: &past_id/1)
     |> stream(:past, [])
     # The roles overview is read when its tab opens; here only whether it is the reader's.
     |> assign(:register?, Applications.overview?(scope, application))
     |> stream(:versions, [])
     |> stream(:environments, [])}
  end

  defp by_kind(environments), do: Enum.sort_by(environments, &{&1.type != :production, &1.name})

  defp subscribe(topics), do: Enum.each(topics, &(:ok = Deployments.subscribe(&1)))

  # EhosWeb.Authorize has let in a holder of ehos.application.register or ehos.application.deploy
  # within this application. The overview is for the first, and lists only the environments they
  # hold it in; a holder of the second alone sees the environments' tabs.
  defp load(socket) do
    case Applications.overview(socket.assigns.current_scope, socket.assigns.application) do
      {:ok, overview} ->
        socket
        |> assign(:register?, true)
        |> stream(:versions, overview.versions, reset: true)
        |> stream(:environments, overview.environments, reset: true)

      {:error, :forbidden} ->
        socket
        |> assign(:register?, false)
        |> stream(:versions, [], reset: true)
        |> stream(:environments, [], reset: true)
    end
  end

  @impl true
  def handle_params(%{"environment" => name} = params, _uri, socket) when is_binary(name) do
    case Enum.find(socket.assigns.tabs, &(&1.name == name)) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "You cannot see #{socket.assigns.application.name} in #{name}.")
         |> push_patch(to: ~p"/applications/#{socket.assigns.application.name}")}

      environment ->
        {:noreply, socket |> gather_tab(environment) |> setting(params)}
    end
  end

  # #767: the template defaults' tab, for whoever may manage the application's secrets; read again
  # each time it is shown, unless an event just read it (#506). Anyone else goes to the page's
  # own address.
  def handle_params(%{"tab" => "template-defaults"} = params, _uri, socket) do
    case socket.assigns do
      %{defaults: defaults} when is_list(defaults) ->
        socket =
          case socket.assigns.gathered do
            :defaults -> assign(socket, :gathered, nil)
            _other -> gathering(socket, &assign_defaults/1)
          end

        # Read again, they may no longer be the person's to manage.
        case socket.assigns.defaults do
          defaults when is_list(defaults) ->
            {:noreply,
             socket
             |> assign(tab: :defaults, environment: nil, logs?: false)
             |> setting(params)}

          nil ->
            {:noreply, back_to(socket, ~p"/applications/#{socket.assigns.application.name}")}
        end

      _none ->
        {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}
    end
  end

  def handle_params(%{"tab" => "builds"} = params, _uri, socket),
    do: {:noreply, builds_tab(socket, params)}

  # #1208: the roles have an address of their own, since the page's own shows the builds; for a
  # holder of ehos.application.register, and anyone else goes to the page's own address.
  def handle_params(%{"tab" => "roles"} = params, _uri, socket) do
    case socket.assigns do
      %{register?: true} ->
        {:noreply, roles_tab(socket, params)}

      _not_theirs ->
        {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}
    end
  end

  # Without a tab or an environment, whoever may read the builds sees them (#1208); otherwise a
  # holder of ehos.application.register sees the roles, someone else their first environment, and
  # someone with neither the template defaults they manage.
  def handle_params(params, _uri, %{assigns: %{builds?: true}} = socket),
    do: {:noreply, builds_tab(socket, params)}

  def handle_params(params, _uri, socket) do
    case socket.assigns do
      %{register?: true} ->
        {:noreply, roles_tab(socket, params)}

      %{tabs: [environment | _]} ->
        {:noreply, socket |> gather_tab(environment) |> setting(params)}

      %{tabs: [], defaults: defaults} when is_list(defaults) ->
        {:noreply,
         push_patch(socket,
           to: ~p"/applications/#{socket.assigns.application.name}?#{[tab: "template-defaults"]}"
         )}

      %{tabs: []} ->
        {:noreply,
         socket
         |> assign(tab: nil, environment: nil, logs?: false, gathered: nil)
         |> setting(params)}
    end
  end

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

  defp gather_tab(socket, environment), do: gathering(socket, &open_tab(&1, environment))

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
    |> assign(:default_form, empty_default_form())
    |> unoffered(params["set"] && is_nil(setting))
  end

  # #688: a form's address, for someone it is not offered to, is its tab's; unless gathering the
  # tab already leads elsewhere. The tab was just gathered, so the patch does not gather it again
  # (#699).
  defp unoffered(%{redirected: nil, assigns: %{application: application}} = socket, true) do
    case socket.assigns do
      %{tab: tab, environment: %{} = environment} when is_binary(tab) ->
        back_to_tab(socket, environment)

      %{tab: :defaults} ->
        push_patch(socket,
          to: ~p"/applications/#{application.name}?#{[tab: "template-defaults"]}"
        )

      %{tab: :versions} ->
        push_patch(socket, to: ~p"/applications/#{application.name}?#{[tab: "roles"]}")

      _none ->
        push_patch(socket, to: ~p"/applications/#{application.name}")
    end
  end

  defp unoffered(socket, _offered_or_redirected), do: socket

  # Whether to offer deploying a build, which the deploy page decides: to one of the application's
  # own ephemeral environments where the person may deploy it, or to a new one they may make
  # (D-156); production is reached by promotion (D-105). `:none` offers nothing.
  defp build_targets(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    targets =
      Enum.filter(tabs, fn environment ->
        environment.type == :ephemeral and environment.application_id == application.id and
          Authority.allowed?(
            scope.person,
            "ehos.application.deploy",
            {:application, application.id, environment.id}
          )
      end)

    if targets == [] and not Environments.makes_ephemeral?(scope, application),
      do: :none,
      else: targets
  end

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

  # #1221: the names of the application's ephemeral environments the reader may remove, as the
  # Environments page offers them.
  # #1222: who may remove which is asked again when the tabs change, or a removal fails, not each
  # time the Builds tab opens or its filter changes; the removal itself is decided again anyway.
  defp build_removable(%{assigns: %{tabs: tabs, build_removable_of: of}} = socket) do
    ids = Enum.map(tabs, & &1.id)

    if ids == of,
      do: socket,
      else: assign(socket, build_removable: removable_names(socket), build_removable_of: ids)
  end

  # The id of the tab of that name the Builds tab offers Remove for, or nil.
  defp offered_id(socket, %{"name" => name}) when is_binary(name), do: offered_id(socket, name)

  defp offered_id(%{assigns: %{tabs: tabs, build_removable: offered}}, name)
       when is_binary(name) do
    if name in offered, do: Enum.find_value(tabs, &(&1.name == name && &1.id))
  end

  defp offered_id(_socket, _params), do: nil

  defp removable_names(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    ephemeral = Enum.filter(tabs, &(&1.application_id == application.id))
    ids = EhosWeb.EnvironmentsLive.removable(scope, ephemeral)
    for environment <- ephemeral, environment.id in ids, into: MapSet.new(), do: environment.name
  end

  # D-156: the application's own ephemeral environments the page shows, by the build of the newest
  # deployment there that may be in force.
  defp builds_running(%{assigns: %{application: application, tabs: tabs}}) do
    in_force = Deployments.in_force_by_environment(application.id)

    for environment <- tabs,
        environment.type == :ephemeral and environment.application_id == application.id,
        %{build_id: build_id} when is_binary(build_id) <- [in_force[environment.id]],
        reduce: %{} do
      running -> Map.update(running, build_id, [environment.name], &(&1 ++ [environment.name]))
    end
  end

  defp open_tab(socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    with {:ok, history} <- Deployments.history(scope, application, environment),
         {:ok, sign_in} <- Agreements.requests(scope, application, environment),
         {:ok, people} <- PeopleAgreements.status(scope, application, environment),
         {:ok, mail} <- MailAgreements.status(scope, application, environment) do
      socket
      |> assign(:sign_in, sign_in)
      |> assign(:people, people)
      |> assign(:mail, mail)
      |> assign_secrets(application, environment)
      |> assign(:tab, environment.id)
      |> assign(:environment, environment)
      # D-93: its logs, for whoever may read them there.
      |> assign(:logs?, Telemetry.readable?(scope, application, environment))
      # The list is streamed, and only the rest is kept.
      |> assign(:history, Map.delete(history, :before))
      # D-134: whether the deployment in force carried graph documents to draw.
      |> assign(
        :graph?,
        history.in_force != nil and Landscape.carried?(history.in_force.deployment.id)
      )
      # #1079: how the landscape there draws it, from its latest active deployment.
      |> assign(:description, Landscape.description(application.id, environment.id))
      |> assign(
        :deploy?,
        Authority.allowed?(
          scope.person,
          "ehos.application.deploy",
          {:application, application.id, environment.id}
        )
      )
      |> stream(:past, history.before, reset: true)
    else
      # A binding removed since the page opened.
      {:error, :forbidden} ->
        socket
        |> put_flash(:error, "You can no longer see #{application.name} in #{environment.name}.")
        |> assign(:tabs, Enum.reject(socket.assigns.tabs, &(&1.id == environment.id)))
        |> push_patch(to: ~p"/applications/#{application.name}")
    end
  end

  # A crash here would put the event, value and all, in the process's crash report: an exception,
  # an exit (a pool's checkout that timed out) or a throw is told as the store's failure, and its
  # kind alone is logged.
  defp set_secret(scope, application, where, name, value),
    do: Secrets.set_guarded(scope, application.name, where, name, value)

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
         |> open_tab(environment)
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
          |> open_tab(environment)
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

  # D-103: the list for whoever may manage or deploy there; nothing for anyone else.
  defp assign_secrets(socket, application, environment) do
    scope = socket.assigns.current_scope

    secrets =
      if Secrets.listable?(scope, application, environment) do
        case Secrets.list(scope, application.name, {:environment, environment.name}) do
          {:ok, secrets} -> secrets
          {:error, _reason} -> nil
        end
      end

    socket
    |> assign(:secrets, secrets)
    |> assign(:secrets_manage?, Secrets.manageable?(scope, application, environment))
  end

  defp set_when(%{versions: [latest | _]}),
    do: "#{at(latest.set_at)}#{if latest.set_by, do: " by #{latest.set_by}"}"

  defp set_when(_secret), do: ""

  @secret_fields %{name: :string, value: :string}
  @default_fields %{template: :string, name: :string, value: :string}

  defp empty_secret_form, do: Forms.form(@secret_fields, %{}, as: :secret)

  defp empty_default_form, do: Forms.form(@default_fields, %{}, as: :default)

  # D-99: the value is kept in no assign, so the form loses it either way, and so does a refused
  # name, which may be a value pasted in the wrong field. A refused name or value is said under its
  # field while the form is shown; any other refusal, or one with no form to show it, empties the
  # form and is said in the flash.
  defp refused_secret_form(socket, form, {{:invalid, field, _rule}, refusal}, given, true)
       when field in ["name", "value"] do
    {fields, as} = secret_form_fields(form)
    drop = if field == "name", do: [:name, :value], else: [:value]
    errors = [{String.to_existing_atom(field), refusal}]

    assign(socket, form, Forms.form(fields, given, as: as, drop: drop, errors: errors))
  end

  defp refused_secret_form(socket, form, {_reason, refusal}, _given, _shown?) do
    {fields, as} = secret_form_fields(form)

    socket
    |> assign(form, Forms.form(fields, %{}, as: as))
    |> put_flash(:error, refusal)
  end

  defp secret_form_fields(:secret_form), do: {@secret_fields, :secret}
  defp secret_form_fields(:default_form), do: {@default_fields, :default}

  # From the default's form back to its tab, its defaults read again here, inside the event's guard
  # (#506), and the patch told not to read them again. A crafted event from elsewhere changes
  # nothing shown.
  defp back_to_defaults(%{assigns: %{setting: :default, application: application}} = socket) do
    socket
    |> assign_defaults()
    |> assign(:gathered, :defaults)
    |> back_to(~p"/applications/#{application.name}?#{[tab: "template-defaults"]}")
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
    |> push_patch(
      to: ~p"/applications/#{socket.assigns.application.name}?#{[environment: environment.name]}"
    )
  end

  defp back_to_tab(socket, _environment), do: marked_if_redirected(socket)

  # A tab gathered again after a refusal that leads elsewhere: what the patch gathers is guarded.
  defp marked_if_redirected(%{redirected: nil} = socket), do: socket
  defp marked_if_redirected(socket), do: assign(socket, :gathered, :redirected)

  # D-98, D-99: each template's defaults for the application, for whoever manages its secrets.
  defp assign_defaults(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    defaults =
      if Secrets.manageable?(scope, application, :application) do
        for template <- Templates.list_templates(),
            {:ok, secrets} <- [Secrets.list(scope, application.name, {:template, template.name})],
            do: %{template: template.name, template_id: template.id, secrets: secrets}
      end

    assign(socket, :defaults, defaults)
  end

  # D-99: a setting moves the deployments given the secret unpinned to its new version.
  defp set_said(name, where, %{version: version, rotated: rotated}) do
    rolled =
      case length(rotated) do
        0 -> ""
        1 -> " 1 deployment restarts with the new version."
        count -> " #{count} deployments restart with the new version."
      end

    "You set the secret #{name} #{where}, version #{version}.#{rolled}"
  end

  defp past_id(%{kind: :deployment, deployment: deployment}), do: "deployment-#{deployment.id}"
  defp past_id(%{kind: :refused, id: id}), do: "refusal-#{id}"

  @doc """
  The sentence for a secret `name` of the application `application` refused for `reason`, in an
  environment or for an environment template: the page's, and EHOS's API's for the same reason
  (`EhosWeb.SecretController`).
  """
  @spec secret_refusal(
          term(),
          String.t() | nil,
          String.t(),
          {:environment | :template, String.t()}
        ) ::
          String.t()
  def secret_refusal(:forbidden, _name, application, {:template, _template}),
    do:
      "You cannot manage the secrets of #{application} for ephemeral environments. This needs ehos.secret.manage on #{application}."

  def secret_refusal(:forbidden, _name, application, {:environment, environment}),
    do:
      "You cannot manage the secrets of #{application} in #{environment}. Ask a person who manages role bindings for a role that grants ehos.secret.manage there."

  def secret_refusal(:not_found, name, _application, {:template, template}),
    do:
      "No secret #{name} has a value for environment template #{template}, or the environment template does not exist. Reload the page."

  def secret_refusal(:not_found, name, _application, {:environment, environment}),
    do: "No secret #{name} exists in #{environment}. Reload the page."

  def secret_refusal({:invalid, field, rule}, _name, _application, _place),
    do: "The #{field} of the secret is not valid. It must be #{rule}."

  def secret_refusal({:in_use, _deployments}, name, _application, {:template, template}),
    do:
      "A deployment that is in force, or about to be, uses #{name} from environment template #{template}, so EHOS did not delete it. Delete it when no such deployment uses it."

  def secret_refusal({:in_use, _deployments}, name, _application, {:environment, environment}),
    do:
      "A deployment that is in force, or about to be, uses #{name} in #{environment}, so EHOS did not delete it. Delete it when no such deployment uses it."

  def secret_refusal(:secrets_unavailable, _name, _application, _place),
    do: "The secret store did not answer, so EHOS did not make the change. Try again."

  # #802: a deployment another took the place of was replaced by it; one that failed, or was
  # withdrawn, was only followed.
  defp followed(%{deployment: %{state: :superseded}}), do: "Replaced by"
  defp followed(_past), do: "Followed by"

  defp next_anchor(%{id: id}, %{deployment: %{id: id}}), do: "deployments"
  defp next_anchor(%{id: id}, _in_force), do: "deployment-#{id}"

  defp next_name(%{id: id}, %{deployment: %{id: id}}), do: "the deployment in force"
  defp next_name(%{id: id}, _in_force), do: "deployment #{String.slice(id, 0, 8)}"

  defp next_rest(next), do: ", on #{at(next.at)}, with #{changed(next.changes)}."

  defp changed([]), do: "the same image, manifest and secrets"

  defp changed(changes) do
    Enum.map_join(changes, ", ", fn
      :image -> "a new image"
      :manifest -> "a new manifest"
      {:secrets, []} -> "new versions of secrets"
      {:secrets, [name]} -> "a new version of the secret #{name}"
      {:secrets, names} -> "new versions of the secrets #{Enum.join(names, ", ")}"
    end)
  end

  defp image(%{kind: :deployment, deployment: deployment}), do: deployment.image
  defp image(%{kind: :refused, image: image}), do: image

  # The digest is the record; the repository is in the title.
  defp short_image(image) when is_binary(image) do
    case String.split(image, "@sha256:", parts: 2) do
      [_repository, hex] -> "sha256:" <> String.slice(hex, 0, 12)
      _other -> image
    end
  end

  defp short_image(nil), do: "none"

  defp at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  @impl true
  # D-65: a deployment moved, by the poller or a decision, this application's or, for the sign-in
  # section, another's there. Only the open tab shows it, and another's move only its sign-in
  # section.
  def handle_info({Deployments, :moved, deployment}, socket) do
    case socket.assigns do
      %{environment: %{id: id} = environment, application: %{id: application_id}}
      when id == deployment.environment_id and application_id == deployment.application_id ->
        {:noreply, open_tab(socket, environment)}

      %{environment: %{id: id} = environment} when id == deployment.environment_id ->
        {:noreply, sign_in_again(socket, environment)}

      # #1129: the Roles tab says which deployment is in force and whether it carries the roles.
      %{tab: :versions, setting: nil, application: %{id: application_id}}
      when application_id == deployment.application_id ->
        {:noreply, load(socket)}

      # #1221: which build runs where, and so whether a build offers Deploy or Remove.
      %{tab: :builds, application: %{id: application_id}}
      when application_id == deployment.application_id ->
        {:noreply, builds_again(socket)}

      _other ->
        {:noreply, socket}
    end
  end

  # A binding removed since the tab opened is handled as open_tab/2 handles it.
  defp sign_in_again(socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    case Agreements.requests(scope, application, environment) do
      {:ok, sign_in} -> assign(socket, :sign_in, sign_in)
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
      case Secrets.delete(scope, application.name, {:environment, environment.name}, name) do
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

    {:noreply, open_tab(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["set_secret", "delete_secret"],
    do: {:noreply, socket}

  # D-99: as an environment's secret is set, the value kept in no assign.
  def handle_event("set_default", params, socket),
    do: guard_secret_event(socket, fn -> set_default_event(params, socket) end)

  def handle_event("delete_default", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    {template, name} = {to_string(params["template"]), to_string(params["name"])}

    socket =
      case Secrets.delete(scope, application.name, {:template, template}, name) do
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

  defp agreed("agree", client, application, environment),
    do:
      "You agreed. The pages of #{client} can get credentials for #{application.name} in " <>
        "#{environment.name}."

  defp agreed("withdraw", client, application, environment),
    do:
      "You withdrew the agreement. The pages of #{client} get no new credentials for " <>
        "#{application.name} in #{environment.name}. A credential that EHOS already issued " <>
        "expires within 10 minutes."

  # An application or an environment, or only its name, as an API caller gave it.
  @typep named :: %{required(:name) => String.t(), optional(atom()) => term()}

  @doc """
  What the tab says of a refused sign-in agreement or withdrawal (D-70), which the API says too
  (`EhosWeb.AgreementController`).
  """
  @spec agreement_refusal(atom(), named(), named()) :: String.t()
  def agreement_refusal(:forbidden, application, environment),
    do:
      "You cannot change the sign-in agreements of #{application.name} in " <>
        "#{environment.name}. Ask a person who manages role bindings for a role that grants " <>
        "ehos.application.deploy there."

  def agreement_refusal(:not_requested, application, environment),
    do:
      "The pages of that application no longer ask for credentials for #{application.name} " <>
        "in #{environment.name}."

  def agreement_refusal(:not_found, _application, _environment),
    do: "The agreement or the environment does not exist."

  defp short(%ManifestVersion{digest: digest}), do: short_digest(digest)

  defp short_digest("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)

  # #1079: the versions of the format the deployment the landscape draws from sent, none read.
  defp unread_versions({:unread, [version]}), do: "version #{version}"
  defp unread_versions({:unread, versions}), do: "versions #{Enum.join(versions, ", ")}"
end

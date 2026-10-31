defmodule EhosWeb.ApplicationLive do
  @moduledoc """
  One application: its roles, as the versions of its manifest in force in each environment, and the
  activation of another version in an environment (D-32); a tab for each environment, with what is
  deployed there (D-52, D-53); and a tab for its secrets for ephemeral environments, by environment
  template (D-98, D-99).

  The Roles tab says, for each environment, which version is in force, how it came there, by a
  deployment or activated by hand, and whether the deployment in force carries it; and, for each
  version, whether it is the latest, where it is in force and deployed, how it arrived, and what
  changed from the version before it (#1129). Activation is the folded "Put another version in
  force", for undoing a change to the roles without a new deployment.

  Activating shows first what it changes against the version in force there now. A role that
  grows gives everyone bound to it more than they had, and the page says so before anything is
  changed. A version whose authority digest is the one in force, such as one that changes only a
  port, changes no one's authority, and the page says that instead (D-52). If another activation
  lands in between, the activation is refused and the page asks for a new review, so what is
  activated is what was shown. The review opens in place of the Roles tab at its own address,
  `?activate=<version id>&activate_in=<environment id>`, once the review is allowed (#767).

  The page opens to anyone who holds `ehos.application.register` or `ehos.application.deploy`
  within the application. The Roles tab and activation are for holders of the first, where they
  hold it. The tab of its secrets for ephemeral environments, `?tab=template-defaults` (the address
  keeps the API's name for them, secret defaults; #1134), is for whoever may manage the application's
  secrets. An environment's tab, `?environment=<name>`, is for holders of either there: the
  deployment in force, with its image and manifest digests, its state and its address, then the
  deployments and refusals before it, with why each failed or was refused, and "Deploy" for a
  holder of `ehos.application.deploy` there. The open tab is read again when one of the
  application's deployments there moves (D-65).

  The Builds tab, `?tab=builds`, is for whoever may read the application's builds (D-146): the
  builds its CI registered, newest first, filtered by a ref GitHub's token named (`&ref=`), each
  with what the token named, linked, and what the run stated, as text; and, for a holder of
  `ehos.application.deploy` in one of the application's ephemeral environments, "Deploy to an
  ephemeral environment", which opens the deploy page for that build (`EhosWeb.DeployLive`).

  An environment's tab also lists the other applications whose pages ask, by their deployment in
  force there, for credentials for this one, and those agreed to, with "Agree" and "Withdraw" for
  a holder of `ehos.application.deploy` there (D-64, D-70).
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  import EhosWeb.CapabilityComponents
  import EhosWeb.SourceComponents

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml.Mail
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.DeploymentIdentities
  alias Ehos.Deployments
  alias Ehos.Environments.Templates
  alias Ehos.Landscape
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.People.Agreements, as: PeopleAgreements
  alias Ehos.Secrets
  alias Ehos.SignIn.Agreements
  alias Ehos.Telemetry

  @form_failed "Something failed after the form was sent, so the page may not show what was set: " <>
                 "look at the list before setting the value again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        {@application.name}
        <:subtitle>
          Which version of its roles applies in each environment, and what is deployed there.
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
          <.icon name="hero-cog-6-tooth" class="size-4" /> Deployments from CI
        </.link>
      </div>

      <nav id="application-tabs" class="flex flex-wrap gap-1 border-b border-line-faint">
        <.tab
          :if={@register?}
          id="tab-versions"
          patch={~p"/applications/#{@application.name}"}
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
          :for={environment <- @tabs}
          id={"tab-#{environment.name}"}
          patch={~p"/applications/#{@application.name}?#{[environment: environment.name]}"}
          active={@tab == environment.id}
        >
          {environment.name}
        </.tab>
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
        Its active deployment here sent no graph documents, so the landscape draws it as a box
        nothing describes. A deployment sends them with <code>ehosctl deploy --graph</code>, once for
        each document <code>mix eh_os_contract.graph --output-dir</code> writes, or with a build that
        holds them.
      </p>
      <p
        :if={is_binary(@tab) and match?({:unread, _}, @description)}
        id="environment-landscape-undescribed"
        class="text-sm text-fg-secondary"
      >
        Its active deployment here sent graph documents only of {unread_versions(@description)},
        which this EHOS does not read, so the landscape draws it as a box nothing describes until
        its pipeline deploys again to an EHOS that reads them.
      </p>

      <p
        :if={not @register? and @tabs == [] and @tab not in [:defaults, :builds]}
        id="no-tabs"
        class="text-sm"
      >
        You may deploy this application, but in no environment there is yet.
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
      />

      <%!-- #767: an activation is reviewed in place of the tab, at its own address. --%>
      <section
        :if={@tab == :versions and is_nil(@setting) and @pending}
        id="activation-review"
        class="space-y-2"
      >
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
          Activate {short(@pending.version)} in {@pending.environment.name}
        </h2>

        <.notice :if={@pending.authority == "unchanged"} id="authority-unchanged">
          This version grants what the version in force grants, so activating it changes no
          one's authority in {@pending.environment.name}.
        </.notice>

        <.notice :if={@pending.described.grants_changed != []} id="grants-changed">
          These capabilities change kind or who may use them, so what everyone bound to a role that holds them in {@pending.environment.name} may do changes:
          <.redescribed changes={@pending.described.grants_changed} />
        </.notice>

        <p
          :if={@pending.diff.grants_widened != []}
          id="grants-widened"
          class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
        >
          These roles' grant rules widen in {@pending.environment.name}: everyone bound to them may let more people in, through the application:
          <.grant_changes changes={@pending.diff.grants_widened} verb="may grant" />
        </p>

        <p
          :if={@pending.described.grantable_grown != []}
          id="grantable-grown"
          class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
        >
          These roles give more in {@pending.environment.name}, and rules that do not change name them: everyone bound to a role that may grant them may give more than before, through the application:
          <.grantable_changes changes={@pending.described.grantable_grown} />
        </p>

        <p
          :if={@pending.diff.roles_grown != []}
          id="roles-grown"
          class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
        >
          Everyone bound to these roles in {@pending.environment.name} gains capabilities:
          <.role_changes
            changes={@pending.diff.roles_grown}
            verb="gains"
            capabilities={@pending.described.capabilities}
          />
        </p>

        <.list>
          <:item title="In force now">{digest_or_none(@pending.in_force)}</:item>
          <:item title="Capabilities added">
            <.capability_list
              names={@pending.diff.capabilities_added}
              capabilities={@pending.described.capabilities}
            />
          </:item>
          <:item title="Capabilities removed">
            <.capability_list
              names={@pending.diff.capabilities_removed}
              capabilities={@pending.described.capabilities}
            />
          </:item>
          <:item title="Roles added">
            <.role_list roles={@pending.described.roles_added} />
          </:item>
          <:item title="Roles removed">{none_or(@pending.diff.roles_removed)}</:item>
          <:item title="Labels, kinds and principals that change">
            <.redescribed changes={@pending.described.redescribed} />
          </:item>
          <:item title="Roles that shrink">
            <.role_changes
              changes={@pending.diff.roles_shrunk}
              verb="loses"
              capabilities={@pending.described.capabilities}
            />
          </:item>
          <:item title="Grant rules that narrow">
            <.grant_changes changes={@pending.diff.grants_narrowed} verb="may no longer grant" />
          </:item>
          <:item title="Hosts outside the installation added">
            <.host_list id="activation-egress-added" hosts={@pending.diff.egress_added} />
          </:item>
          <:item title="Hosts outside the installation removed">
            <.host_list id="activation-egress-removed" hosts={@pending.diff.egress_removed} />
          </:item>
        </.list>

        <p :if={not @pending.hosts_kept} id="activation-hosts-not-deployed" class="text-sm">
          {refusal({:hosts_not_deployed, @pending.environment.name})}
        </p>

        <div class="flex items-center gap-2 pt-2">
          <.button
            :if={@pending.hosts_kept}
            variant="primary"
            id="confirm-activation"
            phx-click="activate"
          >
            Activate
          </.button>
          <.button id="cancel-activation" phx-click="cancel">Cancel</.button>
        </div>
      </section>

      <div
        :if={@tab == :versions and is_nil(@setting) and is_nil(@pending)}
        id="versions-tab"
        class="space-y-8"
      >
        <p id="activation-explained" class="text-sm">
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
            <:action :let={{_id, row}}>
              <.put_in_force
                row={row}
                options={@version_options}
                form={@activation_form}
                chosen={@chosen[row.id]}
              />
            </:action>
            <:empty>
              <span id="no-environments">
                No environments. An environment shows here when an administrator creates it on the
                Environments page.
              </span>
            </:empty>
          </.table>
          <p id="put-in-force-explained" class="text-sm">
            Use "Put another version in force" only to undo a change to the roles without a new
            deployment. EHOS shows who gains and who loses capabilities before it changes anything.
            The image in the environment does not change. EHOS refuses a version that names other
            hosts outside the installation than the deployment in force there.
          </p>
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
            <:col :let={{_id, row}} label="Roles">
              <details class="all-roles" phx-mounted={JS.ignore_attributes("open")}>
                <summary class="cursor-pointer whitespace-nowrap rounded-sm text-fg focus-ring">
                  {roles_count(row.roles)}
                </summary>
                <div class="mt-2 min-w-64 space-y-1.5">
                  <.role :for={role <- row.roles} role={role} folded />
                  <p class="pt-1.5 text-xs text-fg-tertiary">Hosts outside the installation:</p>
                  <.host_list hosts={row.egress} />
                </div>
              </details>
            </:col>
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
  slot :inner_block, required: true

  defp tab(assigns) do
    ~H"""
    <.link
      id={@id}
      patch={@patch}
      aria-current={@active && "page"}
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

  # #1129: the version in force in an environment, since when, and how it came there: with a
  # deployment, which a promotion may have decided, or activated by hand.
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
          Activated by hand{by(put.by)} on {at(put.at)}.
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

  # #1129: a secondary action, folded: the versions not in force there, each reviewed first.
  attr :row, :map, required: true
  attr :options, :list, required: true
  attr :form, :any, required: true
  attr :chosen, :string, default: nil

  defp put_in_force(assigns) do
    in_force = assigns.row.in_force && assigns.row.in_force.id

    assigns =
      assign(assigns, :options, for({_l, id} = o <- assigns.options, id != in_force, do: o))

    ~H"""
    <details
      :if={@options != []}
      id={"put-in-force-#{@row.id}"}
      class="text-left font-normal"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary class="cursor-pointer rounded-sm text-[13px] text-fg-secondary underline focus-ring">
        Put another version in force
      </summary>
      <%!-- The version chosen is kept, so reading the tab again when a deployment moves does not
           change it under the person choosing (#1129). --%>
      <.form
        for={@form}
        id={"review-#{@row.id}"}
        phx-change="choose"
        phx-submit="review"
        class="mt-2 flex items-center gap-2"
      >
        <input type="hidden" name="environment_id" value={@row.id} />
        <select name="version_id" class="select select-sm min-w-0 flex-1" aria-label="Version">
          <option :for={{label, id} <- @options} value={id} selected={id == @chosen}>
            {label}
          </option>
        </select>
        <.button id={"review-button-#{@row.id}"} class="btn btn-secondary btn-sm">
          Review
        </.button>
      </.form>
    </details>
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
        No role, capability, grant rule or host outside the installation is added or removed, and
        no role gains or loses a capability. A label, a kind or the principals of a capability
        can still change: the review of an activation shows them.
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
          The deployment of {@application.name} in force in {@environment.name}, if any: what runs
          there, or is being started, and its state.
          <%= if @environment.type == :production do %>
            <%!-- D-105: production is reached only by promoting a candidate. --%>
            A new image reaches it only by promotion: deployed to an ephemeral environment first,
            then approved on the candidates and promotions page, linked above. Which version of its roles applies there can also be changed on the Roles tab,
            without deploying.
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
                None: it serves nothing public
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
          The other deployments of {@application.name} to {@environment.name}, and those refused
          before they ran, newest first, the latest {Deployments.history_limit()} of each, with how
          each ended or where it stands: superseded by a later one, failed, or refused. Each says
          which deployment came next and what that one changed: the image, the manifest, or only
          the versions of secrets, as setting a secret's value rolls them; and in production, the
          promotion that brought it.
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
          <:empty><span id="no-past-deployments">Nothing before it.</span></:empty>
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
        The pages of these applications ask for credentials for {@application.name} in {@environment.name}. Their pages get one only once someone who may deploy {@application.name} here agrees, and act there with the roles of whoever signs in.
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
            Agree
          </.button>
          <.button
            :if={request.agreement}
            id={"withdraw-#{request.client}"}
            phx-click="withdraw"
            phx-value-client={request.client}
          >
            Withdraw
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
        The credentials {@application.name} gets in {@environment.name}. Nobody reads a value back here, or anywhere: you see that it is set, its version, and who set it when.
        Setting a new value restarts the deployments in force there that use it without a pinned
        version{if(@environment.type == :production,
          do: ", without a promotion, since the image stays the same",
          else: ""
        )}. A secret a deployment in force uses cannot be deleted.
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
        No secret is set for {@application.name} in {@environment.name}.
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
            data-confirm={"Delete #{secret.name} in #{@environment.name}, with every version? It is refused while a deployment in force there uses it."}
          >
            Delete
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
        A new value is a new version; deployments given the secret unpinned roll to it. Nobody reads it back.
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
        <.button variant="primary" id="set-secret" type="submit">Set</.button>
      </.form>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :builds, :list, required: true
  attr :refs, :list, required: true
  attr :ref, :string, default: nil
  attr :targets, :list, required: true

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
        <:col :let={build} label="Registered">
          <span class="eh-record whitespace-nowrap">{at(build.registered_at)}</span>
          <span :if={build.registered_by_person} class="block text-xs text-fg-secondary">
            by {build.registered_by_person.email}
          </span>
        </:col>
        <%!-- The decision is made on the deploy page, which asks where and previews it first. --%>
        <:action :let={build} :if={@targets != []}>
          <.link
            id={"deploy-build-#{build.id}"}
            navigate={~p"/deploy?#{[application: @application.name, build: build.id]}"}
            class="btn btn-secondary whitespace-nowrap"
          >
            Deploy to an ephemeral environment
          </.link>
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
        This installation has no environment template. A person who manages environments makes one on the Templates page.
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
          {@application.name} asks to read the company's people in {@environment.name}. It reads them only once a people manager agrees, on the people page, and only while its deployment here still asks.
        <% else %>
          {@application.name} no longer asks to read the company's people in {@environment.name}, so it reads none. The agreement holds for a later deployment that asks again, until a people manager withdraws it on the people page.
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
          {@application.name} asks to {Mail.asked(struct!(Mail, @request.asks))} in {@environment.name}. It sends only as far as a mail agreement allows, given on the Installation page, and only while its deployment here still asks.
        <% else %>
          {@application.name} no longer asks to send mail in {@environment.name}, so it sends none. The mail agreement holds for a later deployment that asks again, until it is withdrawn on the Installation page.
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

    tabs = Deployments.visible_environments(scope, application)

    # D-65, and D-70: the sign-in section lists other applications' deployments there. Every move
    # in an environment, this application's included, is sent on its topic, once.
    :ok =
      if connected?(socket),
        do: subscribe(Enum.map(tabs, &{:environment, &1.id})),
        else: :ok

    {:ok,
     socket
     |> assign(:activation_form, to_form(%{}))
     |> assign(:chosen, %{})
     |> assign(:pending, nil)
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
     |> assign(builds: [], build_refs: [], build_ref: nil, build_targets: [])
     |> stream_configure(:past, dom_id: &past_id/1)
     |> stream(:past, [])
     |> load()}
  end

  defp subscribe(topics), do: Enum.each(topics, &(:ok = Deployments.subscribe(&1)))

  # EhosWeb.Authorize has let in a holder of ehos.application.register or ehos.application.deploy
  # within this application. The overview is for the first, and lists only the environments they
  # hold it in; a holder of the second alone sees the environments' tabs.
  defp load(socket) do
    case Applications.overview(socket.assigns.current_scope, socket.assigns.application) do
      {:ok, overview} ->
        socket
        |> assign(:register?, true)
        |> assign(
          :version_options,
          Enum.map(
            overview.versions,
            &{"#{short(&1.version)}, #{at(&1.version.inserted_at)}", &1.id}
          )
        )
        |> stream(:versions, overview.versions, reset: true)
        |> stream(:environments, overview.environments, reset: true)

      {:error, :forbidden} ->
        socket
        |> assign(:register?, false)
        |> assign(:version_options, [])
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
         |> put_flash(:error, "You may not see #{socket.assigns.application.name} in #{name}.")
         |> push_patch(to: ~p"/applications/#{socket.assigns.application.name}")}

      environment ->
        {:noreply, socket |> assign(:pending, nil) |> gather_tab(environment) |> setting(params)}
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
             |> assign(tab: :defaults, environment: nil, logs?: false, pending: nil)
             |> setting(params)}

          nil ->
            {:noreply, back_to(socket, ~p"/applications/#{socket.assigns.application.name}")}
        end

      _none ->
        {:noreply, push_patch(socket, to: ~p"/applications/#{socket.assigns.application.name}")}
    end
  end

  # D-146: the builds, read again each time they are shown, for whoever may read them; anyone else
  # goes to the page's own address.
  def handle_params(%{"tab" => "builds"} = params, _uri, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    ref = if params["ref"] in [nil, ""], do: nil, else: params["ref"]

    # The listing first: a reader it refuses is recorded, as the API records them.
    with {:ok, builds} <- Builds.list(scope, application.name, ref: ref),
         {:ok, refs} <- Builds.refs(scope, application.name) do
      {:noreply,
       socket
       |> assign(tab: :builds, environment: nil, logs?: false, pending: nil, setting: nil)
       # The commits each build stated before it are its promotion's to show, not the list's.
       |> assign(builds: Enum.map(builds, &%{&1 | stated: Map.delete(&1.stated, "commits")}))
       |> assign(build_refs: refs, build_ref: ref)
       |> assign(:build_targets, build_targets(socket))}
    else
      {:error, _not_theirs} ->
        {:noreply,
         socket
         |> assign(:builds?, false)
         |> push_patch(to: ~p"/applications/#{application.name}")}
    end
  end

  # Without an environment, a holder of ehos.application.register sees the roles, someone else
  # their first environment, and someone with neither the template defaults they manage.
  def handle_params(params, _uri, socket) do
    case socket.assigns do
      %{register?: true} ->
        socket = socket |> versions() |> assign(tab: :versions, environment: nil, logs?: false)
        {:noreply, socket |> setting(params) |> activation(params)}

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

  # #506: once a value is set, the tab is gathered again inside the event's guard, and the patch the
  # event asks for, which runs in the same message, does not gather it again outside: a crash there
  # would end the view with the event, value and all, as its crash report's last message.
  defp gather_tab(%{assigns: %{gathered: id}} = socket, %{id: id}),
    do: assign(socket, :gathered, nil)

  defp gather_tab(socket, environment), do: gathering(socket, &open_tab(&1, environment))

  # The versions, read again when they are come back to, from an environment's tab or the
  # default's form, since what was streamed to them while they were not shown is gone; inside the
  # event's guard once a value is set, as above. Shown already, or first, they were read by mount.
  defp versions(%{assigns: %{gathered: :versions}} = socket), do: assign(socket, :gathered, nil)
  defp versions(%{assigns: %{tab: nil}} = socket), do: socket
  defp versions(%{assigns: %{tab: :versions, setting: nil, pending: nil}} = socket), do: socket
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

      _versions_or_none ->
        push_patch(socket, to: ~p"/applications/#{application.name}")
    end
  end

  defp unoffered(socket, _offered_or_redirected), do: socket

  # The application's own ephemeral environments where the person may deploy it: whether to offer
  # deploying a build, which the deploy page decides; production is reached by promotion (D-105).
  defp build_targets(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    Enum.filter(tabs, fn environment ->
      environment.type == :ephemeral and environment.application_id == application.id and
        Authority.allowed?(
          scope.person,
          "ehos.application.deploy",
          {:application, application.id, environment.id}
        )
    end)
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
        |> put_flash(:error, "You may no longer see #{application.name} in #{environment.name}.")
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

      # The form stays, with the reason beside it, while the person may still set there.
      {:error, reason} ->
        socket =
          socket
          |> assign(:secret_form, empty_secret_form())
          |> put_flash(:error, secret_refusal(reason, name, application, environment))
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

      # The form stays, with the reason beside it, while there are defaults the person may set.
      {:error, reason} ->
        socket =
          socket
          |> assign(:default_form, empty_default_form())
          |> put_flash(:error, default_refusal(reason, name, application, template))
          |> assign_defaults()

        case socket.assigns.defaults do
          [_ | _] -> {:noreply, socket}
          _none -> {:noreply, back_to_defaults(socket)}
        end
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

  defp empty_secret_form, do: to_form(%{"name" => "", "value" => ""}, as: :secret)

  defp empty_default_form,
    do: to_form(%{"template" => "", "name" => "", "value" => ""}, as: :default)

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
        1 -> " One deployment rolls to it."
        count -> " #{count} deployments roll to it."
      end

    "#{name} is set #{where}, version #{version}.#{rolled}"
  end

  defp past_id(%{kind: :deployment, deployment: deployment}), do: "deployment-#{deployment.id}"
  defp past_id(%{kind: :refused, id: id}), do: "refusal-#{id}"

  # As secret_refusal/4 says them, for an environment template: in the console's words, which
  # ehosctl is to share (EmpoweredHouse/ehos-tools#693); the API keeps its own sentences.
  defp default_refusal(:forbidden, _name, application, _template),
    do:
      "You cannot manage the secrets of #{application.name} for ephemeral environments. This needs ehos.secret.manage on #{application.name}."

  defp default_refusal(:not_found, name, _application, template),
    do:
      "No secret #{name} has a value for environment template #{template}, or the environment template does not exist. Reload the page."

  defp default_refusal({:in_use, _deployments}, name, _application, template),
    do:
      "A deployment that is in force, or about to be, uses #{name} from environment template #{template}, so EHOS did not delete it. Delete it when no such deployment uses it."

  defp default_refusal(reason, name, application, _template),
    do: secret_refusal(reason, name, application, %{name: "the environment template"})

  # The same sentences the API says (docs/secrets-api.md).
  defp secret_refusal(:forbidden, _name, application, environment),
    do:
      "Managing #{application.name}'s secrets in #{environment.name} needs ehos.secret.manage there."

  defp secret_refusal(:not_found, name, _application, environment),
    do: "No secret is named #{name} in #{environment.name}."

  defp secret_refusal({:invalid, field, rule}, _name, _application, _environment),
    do: "A secret's #{field} is #{rule}."

  defp secret_refusal({:in_use, _deployments}, name, _application, environment),
    do:
      "#{name} is what a deployment in #{environment.name} runs with; it is deleted once no deployment that may be in force resolves to it."

  defp secret_refusal(:secrets_unavailable, _name, _application, _environment),
    do: "The secret store did not answer, so nothing was set. Try again."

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
      %{tab: :versions, setting: nil, pending: nil, application: %{id: application_id}}
      when application_id == deployment.application_id ->
        {:noreply, load(socket)}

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
  # An event can carry anything, or nothing, for either id: the review authorizes it first all the
  # same, and records a refusal.
  # #767: the review is authorized here, as before, so a refusal is said and recorded for anyone
  # (FM-21), and opens at its own address only when allowed, which handle_params reads.
  def handle_event("review", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    params = if is_map(params), do: params, else: %{}
    {version, environment} = {params["version_id"], params["environment_id"]}

    case Applications.review(scope, application, version, environment) do
      {:ok, _pending} ->
        path =
          ~p"/applications/#{application.name}?#{[activate: version, activate_in: environment]}"

        {:noreply, push_patch(socket, to: path)}

      {:error, :not_its_environment} ->
        {:noreply, put_flash(socket, :error, refusal(:not_its_environment))}

      {:error, :forbidden} ->
        {:noreply, forbidden(socket, "review")}

      {:error, :not_found} ->
        {:noreply, not_found(socket)}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, back_to_roles(socket)}

  def handle_event("choose", %{"environment_id" => environment, "version_id" => version}, socket)
      when is_binary(environment) and is_binary(version),
      do: {:noreply, update(socket, :chosen, &Map.put(&1, environment, version))}

  def handle_event("choose", _params, socket), do: {:noreply, socket}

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
          put_flash(socket, :error, agreement_refusal(action, reason, application, environment))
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
            "#{name} is deleted in #{environment.name}, with every version."
          )

        {:error, reason} ->
          put_flash(socket, :error, secret_refusal(reason, name, application, environment))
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
          put_flash(socket, :error, default_refusal(reason, name, application, template))
      end

    {:noreply, assign_defaults(socket)}
  end

  def handle_event("activate", _params, %{assigns: %{pending: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("activate", _params, socket) do
    %{version: version, environment: environment, in_force: in_force} = socket.assigns.pending
    replacing = in_force && in_force.id

    case Applications.activate(socket.assigns.current_scope, version, environment,
           replacing: replacing
         ) do
      {:ok, _in_force} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{short(version)} is in force in #{environment.name}.")
         |> back_to_roles()}

      {:error, :changed} ->
        {:noreply,
         socket |> put_flash(:error, refusal({:changed, environment.name})) |> back_to_roles()}

      {:error, :forbidden} ->
        {:noreply, socket |> forbidden("activate in #{environment.name}") |> back_to_roles()}

      # D-58: the environment was removed after the review.
      {:error, :not_found} ->
        {:noreply, socket |> not_found() |> back_to_roles()}

      {:error, :not_its_environment} ->
        {:noreply, socket |> put_flash(:error, refusal(:not_its_environment)) |> back_to_roles()}

      {:error, :hosts_not_deployed} ->
        {:noreply,
         socket
         |> put_flash(:error, refusal({:hosts_not_deployed, environment.name}))
         |> back_to_roles()}
    end
  end

  # #767: an activation's address read, its review in place of the tab; anything else there is
  # the tab. A review refused goes back to the tab's address, which says why.
  defp activation(%{assigns: %{setting: nil}} = socket, %{"activate" => version} = params)
       when is_binary(version) do
    %{current_scope: scope, application: application} = socket.assigns

    case Applications.review(scope, application, version, params["activate_in"]) do
      {:ok, pending} ->
        assign(socket, :pending, pending)

      {:error, :not_its_environment} ->
        socket |> put_flash(:error, refusal(:not_its_environment)) |> back_to_roles()

      {:error, :forbidden} ->
        socket |> forbidden("review") |> back_to_roles()

      {:error, _not_found} ->
        socket |> not_found() |> back_to_roles()
    end
  end

  defp activation(socket, _params), do: assign(socket, :pending, nil)

  # Back to the Roles tab, read again here so the patch does not read it again (#506), unless
  # something already leads elsewhere.
  defp back_to_roles(%{assigns: %{application: application}} = socket) do
    socket
    |> assign(:pending, nil)
    |> load()
    |> assign(:gathered, :versions)
    |> back_to(~p"/applications/#{application.name}")
  end

  defp agreed("agree", client, application, environment),
    do: "#{client}'s pages may get credentials for #{application.name} in #{environment.name}."

  defp agreed("withdraw", client, application, environment),
    do:
      "#{client}'s pages get no more credentials for #{application.name} in " <>
        "#{environment.name}; one already issued expires within ten minutes."

  # An application or an environment, or only its name, as an API caller gave it.
  @typep named :: %{required(:name) => String.t(), optional(atom()) => term()}

  @doc """
  What the tab says of a refused sign-in agreement or withdrawal (D-70), which the API says too
  (`EhosWeb.AgreementController`).
  """
  @spec agreement_refusal(String.t(), atom(), named(), named()) :: String.t()
  def agreement_refusal(action, :forbidden, application, environment),
    do:
      "Only someone who may deploy #{application.name} in #{environment.name} may #{action} " <>
        "(ehos.application.deploy)."

  def agreement_refusal(_action, :not_requested, application, environment),
    do: "That application's pages no longer ask for #{application.name} in #{environment.name}."

  def agreement_refusal(_action, :not_found, _application, _environment),
    do: "There is no such agreement, or the environment was removed."

  defp not_found(socket) do
    socket
    |> put_flash(:error, refusal(:not_found))
    |> assign(:pending, nil)
  end

  defp forbidden(socket, action) do
    socket
    |> put_flash(:error, refusal({:forbidden, action}))
    |> assign(:pending, nil)
  end

  @doc """
  The sentence for a refused review or activation: the page's, and EHOS's API's for the same
  reason (`docs/refusals.md`). `action` is what was refused, "review" or "activate in ENVIRONMENT".
  """
  @spec refusal(
          :not_found
          | :not_its_environment
          | {:forbidden, String.t()}
          | {:changed, String.t()}
          | {:hosts_not_deployed, String.t()}
        ) :: String.t()
  def refusal(:not_found), do: "That version or environment does not exist."

  def refusal(:not_its_environment),
    do:
      "That environment is an ephemeral one of another application, which alone is put in force there."

  def refusal({:forbidden, action}), do: "To #{action} needs ehos.application.register there."

  def refusal({:changed, environment}),
    do: "The version in force in #{environment} changed after the review. Review again."

  # D-135 (#902): only a deployment changes the hosts outside the installation an application
  # reaches.
  def refusal({:hosts_not_deployed, environment}),
    do:
      "That version names other hosts outside the installation than the deployment in " <>
        "#{environment}. Only a deployment changes them: deploy that version instead."

  defp short(%ManifestVersion{digest: digest}), do: short_digest(digest)

  defp short_digest("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)

  defp digest_or_none(nil), do: "none"
  defp digest_or_none(version), do: short(version)

  defp none_or([]), do: "none"
  defp none_or(names), do: Enum.join(names, ", ")

  # #1079: the versions of the format the deployment the landscape draws from sent, none read.
  defp unread_versions({:unread, [version]}), do: "version #{version}"
  defp unread_versions({:unread, versions}), do: "versions #{Enum.join(versions, ", ")}"
end

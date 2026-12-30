defmodule EhosWeb.PromotionsLive do
  @moduledoc """
  The tab Promotions of an application (D-235), at `/applications/:name/promotions`, for whoever
  holds `ehos.application.deploy`, `ehos.application.register` or `ehos.release.approve` within
  the application: its versions, each with its step on the way to production and the one action
  for it, as `EhosWeb.ApplicationLive.Versions` joins the builds and `Ehos.Promotions.overview/3`;
  one sentence for each production environment; and the latest promotions (D-105).

  A build offers "Deploy to an ephemeral environment", which opens the deploy page
  (`EhosWeb.DeployLive`), to whoever may deploy there, and "Remove <environment>" for an ephemeral
  environment it runs in, to whoever may remove it, which opens the typed removal under the list
  (D-146, D-156). A candidate, a deployment active in an ephemeral environment, shows its address,
  to try it, and "Promote <its environment> to <environment>" for each production environment
  where the person may deploy. Where a promotion of that candidate already waits, the line links its review instead, for
  anyone who reads the page, so an approver is led to it rather than to a request of their own;
  one the version in force has moved past is linked beside "Promote". Asking while someone else's
  request waits there is refused until the person says, on a notice that names it, that theirs
  replaces that one. The builds are filtered by a ref GitHub's token named (`?ref=`).

  A promotion is reviewed on a page of its own, `/applications/:name/promotions/:id`, and
  the list only lists; the address it had below the list, `?promotion=<id>`, patches there, so
  links in mail and bookmarks keep leading to it. Its review shows what its approval binds to (the candidate's image
  and manifest digests, and the authority it puts in force against the version in force now), why
  production would refuse it today, what was not checked, and whether four eyes holds. A candidate
  made from a build shows the build, and, to whoever sees production's side, the review
  lists the commits its run stated between production's commit and its own, under GitHub's
  comparison. Approving,
  refusing with a reason and withdrawing go through `Ehos.Promotions`, which checks and records
  each, as the API does.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: [
      "ehos.application.register",
      "ehos.application.deploy",
      "ehos.release.approve"
    ],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Builds,
    only: [build_removable: 1, build_targets: 1, builds_running: 1, offered_id: 2]

  import EhosWeb.ApplicationLive.Versions, only: [production: 1, versions: 1]
  import EhosWeb.CapabilityComponents
  import EhosWeb.EiExportComponents
  import EhosWeb.SourceComponents

  alias Ehos.Applications.EhosYaml.Compute
  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.Promotions
  alias EhosWeb.ApplicationLive.NextStep
  alias EhosWeb.ApplicationLive.Tabs
  alias EhosWeb.ApplicationLive.Versions
  alias EhosWeb.EnvironmentRemoval
  alias EhosWeb.Forms

  @no_such "EHOS cannot show this promotion. " <>
             "It does not belong to this application, or you cannot read it."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <%!-- D-239: the application's header on every page; one promotion's line under the tabs. --%>
      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]} />
      <.object_tabs tabs={@object.tabs} active="promotions" />
      <.level_header
        :if={@live_action == :show}
        title="Review of a promotion"
        back={{"All promotions", ~p"/applications/#{@application.name}/promotions"}}
        patch
      />
      <p id="promotions-page-explained" class="text-sm text-fg-secondary">
        A promotion moves a version of {@application.name} to production. People try the version
        in an ephemeral environment first. A person with the process owner role or the
        administrator role then approves or refuses the promotion.
        <.docs_link path="architecture/operation/promotion.md">Promotion to production</.docs_link>
      </p>

      <.notice :if={not @four_eyes} id="four-eyes-off">
        Four eyes is off on this installation. The person who deployed a candidate or asked for
        its promotion can approve it. EHOS records each such approval as a self-approval.
      </.notice>

      <%!-- #764: the list only lists; a promotion is reviewed and decided on its own page. --%>
      <div :if={@live_action == :index} class="space-y-6">
        <%!-- The newest build's next step first; then D-235: one row for each production
             environment, and one row for each version, with its step and its action. --%>
        <NextStep.card application={@application} step={@next_step} promote={:request} />

        <.table_card
          id="production-card"
          title="Production environments"
          count={length(@overview.production)}
        >
          <:description>
            The version that runs in each production environment now. Only a promotion brings a
            new version there.
          </:description>
          <:empty>
            No production environment. A production environment shows here when an administrator
            makes one.
          </:empty>
          <.production
            application={@application}
            overview={@overview}
            review_path={&review_path(@application, &1)}
          />
        </.table_card>

        <.versions
          application={@application}
          rows={@rows}
          refs={@build_refs}
          ref={@build_ref}
          targets={@build_targets}
          removable={@build_removable}
          removing={@removing}
          removal_refused={@removal_refused}
          by_hand?={@by_hand?}
          overview={@overview}
          promotable={@promotable}
          review_path={&review_path(@application, &1)}
        >
          <:notice :if={@replacing}>
            <.replace_notice application={@application} replacing={@replacing} />
          </:notice>
          <:notice :if={@breaking}>
            <.break_notice breaking={@breaking} />
          </:notice>
        </.versions>

        <.table_card id="promotions" title="Latest promotions" count={length(@overview.promotions)}>
          <:description>
            This list shows the latest {Promotions.history_limit()} promotions of {@application.name} to production, newest first. Each row shows who asked for the promotion and who decided
            it. The review of a promotion shows what an approval makes current.
          </:description>
          <:empty>
            <span id="no-promotions">
              No promotions. A promotion shows here when a person asks to move a candidate to
              production.
            </span>
          </:empty>
          <.table
            id="promotions-list"
            rows={@overview.promotions}
            row_id={&"promotion-#{&1.promotion.id}"}
            row_link={&{:patch, review_path(@application, &1.promotion.id)}}
            row_label={&promotion_label/1}
          >
            <:col :let={listed} label="To">{listed.promotion.environment.name}</:col>
            <:col :let={listed} label="From">{listed.promotion.candidate.environment.name}</:col>
            <:col :let={listed} label="State">
              <.badge kind={kind(listed.promotion.state)}>{listed.promotion.state}</.badge>
            </:col>
            <:col :let={listed} label="Asked by">{listed.requested_by}</:col>
            <:col :let={listed} label="Decided by">
              {listed.decided_by}
              <%!-- #750: an approval without a second person says so where it is listed. --%>
              <.badge
                :if={listed.promotion.self_approved}
                id={"self-approved-#{listed.promotion.id}"}
                kind={:neutral}
              >
                self-approved
              </.badge>
            </:col>
            <%!-- A reason may be 1024 characters: two lines here, whole in its review. --%>
            <:col :let={listed} label="Reason">
              <span
                :if={listed.promotion.reason}
                id={"reason-#{listed.promotion.id}"}
                class="line-clamp-2 max-w-xs break-words"
                title={listed.promotion.reason}
              >
                {listed.promotion.reason}
              </span>
            </:col>
          </.table>
        </.table_card>
      </div>

      <%!-- The request it would replace is reviewed with the notice still offering to replace it. --%>
      <.replace_notice
        :if={
          @live_action == :show and @replacing != nil and @review != nil and
            @replacing.waiting == @review.promotion.id
        }
        application={@application}
        replacing={@replacing}
        current={@review.promotion.id}
      />

      <.review
        :if={@live_action == :show and @review}
        review={@review}
        reason_form={@reason_form}
        refusing?={@refusing?}
        assistants_all?={@assistants_all?}
        path={review_path(@application, @review.promotion.id)}
        refuse_path={review_path(@application, @review.promotion.id, refuse: true)}
      />
    </Layouts.app>
    """
  end

  # What tells one promotion of the list from another to a screen reader: the same environments
  # and state come back often, the person and the time do not.
  defp promotion_label(listed) do
    promotion = listed.promotion

    "Promotion to #{promotion.environment.name} from #{promotion.candidate.environment.name}, " <>
      "asked by #{listed.requested_by || "someone else"} " <>
      "#{Calendar.strftime(promotion.inserted_at, "%Y-%m-%d %H:%M UTC")}, #{promotion.state}"
  end

  attr :application, :map, required: true
  attr :replacing, :map, required: true
  attr :current, :string, default: nil, doc: "the promotion whose page shows it, if any"

  defp replace_notice(assigns) do
    ~H"""
    <.notice id="replace-request">
      Another person asked for a promotion to {@replacing.environment}. Their request waits for
      approval. If you replace it, EHOS withdraws their request and records yours.
      <span class="mt-2 flex flex-wrap items-center gap-2">
        <.link
          :if={@replacing.waiting != @current}
          id={"replacing-review-#{@replacing.waiting}"}
          patch={review_path(@application, @replacing.waiting)}
          class="underline"
        >
          Review the request by {@replacing.requested_by || "someone else"}
        </.link>
        <.button
          id="replace"
          phx-click="request"
          phx-value-candidate={@replacing.candidate}
          phx-value-environment={@replacing.environment}
          phx-value-replace={@replacing.waiting}
          phx-value-break={@replacing[:break]}
        >
          Replace their request
        </.button>
      </span>
    </.notice>
    """
  end

  attr :breaking, :map, required: true

  # D-132: a request refused for the readers it breaks may be asked for again as a break on
  # purpose, with a reason; it then waits for someone who may approve both sides.
  defp break_notice(assigns) do
    ~H"""
    <.notice id="break-readers">
      This promotion to {@breaking.environment} breaks what other applications read there:
      <span :for={refusal <- @breaking.refusals} class="block">{refusal}</span>
      <.form
        for={@breaking.form}
        id="break-form"
        phx-submit="request"
        class="mt-2 space-y-2"
      >
        <input type="hidden" name="candidate" value={@breaking.candidate} />
        <input type="hidden" name="environment" value={@breaking.environment} />
        <.input
          field={@breaking.form[:reason]}
          type="textarea"
          label="Reason to break them"
          maxlength="1024"
          required
        />
        <p class="text-sm text-fg-muted">
          The promotion then waits for a person who can approve promotions of each application that
          it breaks.
        </p>
        <.button id="break-request" class="btn btn-secondary">
          Ask for the promotion and break them
        </.button>
      </.form>
    </.notice>
    """
  end

  attr :review, :map, required: true
  attr :reason_form, :any, required: true
  attr :refusing?, :boolean, required: true
  attr :assistants_all?, :boolean, required: true
  attr :path, :string, required: true
  attr :refuse_path, :string, required: true

  defp review(assigns) do
    ~H"""
    <section id="promotion-review" class="space-y-3">
      <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
        Promote {short(@review.promotion.image_digest)} from {@review.promotion.candidate.environment.name} to {@review.promotion.environment.name}
      </h2>

      <.notice
        :if={@review.promotion.state == :requested and not service?(@review)}
        id="not-verified"
      >
        The candidate ran in {@review.promotion.candidate.environment.name}. EHOS did not check
        that its image serves the specifications that its manifest names. If you approve, you
        confirm that the candidate does what it must do. EHOS checks what other applications read
        from it by the names and versions that they subscribe to. EHOS does not check the fields
        that they use.
      </.notice>

      <%!-- D-175 (#1645): a utility service has no contract, so nothing of it is checked by name. --%>
      <.notice
        :if={@review.promotion.state == :requested and service?(@review)}
        id="not-verified"
        data-kind="service"
      >
        The candidate ran in {@review.promotion.candidate.environment.name}. {@review.promotion.application.name} is a utility service: a program with no contract. If you approve,
        you confirm that the candidate does what the applications that call it need. EHOS does not
        check what these applications send {@review.promotion.application.name}, or what {@review.promotion.application.name} answers.
      </.notice>

      <.notice
        :if={
          (@review.promotion.state == :requested and @review.callers) && @review.callers.named != []
        }
        id="callers-agreed"
      >
        This promotion adds hosts outside the installation. If you approve, you also agree for each
        application that calls {@review.promotion.application.name} in {@review.promotion.environment.name}. What these applications send {@review.promotion.application.name} can then reach the
        added hosts. <span class="block">Applications:</span>
        <span :for={named <- @review.callers.named} class="block font-mono">{named}</span>
        <span class="block">Hosts that each application then reaches:</span>
        <span :for={host <- @review.callers.adds} class="block font-mono">{host}</span>
        <span :if={not @review.callers.held} class="block">
          Only a person who can approve promotions of each of these applications can approve this
          promotion.
        </span>
      </.notice>

      <.notice
        :if={(@review.promotion.state == :requested and @review.callers) && @review.callers.changed}
        id="callers-changed"
      >
        The hosts that this promotion adds, or the applications that call {@review.promotion.application.name}, changed after the request. Nobody can approve this promotion now. Ask for the
        promotion again.
      </.notice>

      <.notice :if={@review.service_callers} id="service-callers">
        <span :if={service_callers?(@review.service_callers)}>
          These applications ask to call {@review.promotion.application.name} in {@review.promotion.environment.name} now, or have a service agreement for it:
        </span>
        <span :if={not service_callers?(@review.service_callers)}>
          No application asks to call {@review.promotion.application.name} in {@review.promotion.environment.name} now.
        </span>
        <span
          :for={caller <- @review.service_callers.named}
          id={"service-caller-#{caller.application}"}
          class="block"
        >
          <span class="font-mono">{caller.application}</span>: {caller_state(caller)}
        </span>
        <span :if={@review.service_callers.others} id="service-caller-others" class="block">
          {@review.service_callers.others}
        </span>
      </.notice>

      <.notice :if={@review.breaks != []} id="breaks-readers">
        The requester asked to break other applications on purpose. Reason: {@review.promotion.break_reason}
        <span :for={broken <- @review.breaks} class="block">{broken}</span>
        <span :if={not @review.breaks_held} class="block">
          Only a person who can approve promotions of each application that it breaks can approve
          this promotion.
        </span>
      </.notice>

      <.notice :if={@review.readers_said != []} id="readers-said">
        EHOS could not check these points about the applications that read from it:
        <span :for={said <- @review.readers_said} class="block">{said}</span>
      </.notice>

      <.notice :if={@review.changed} id="in-force-changed">
        The current version in {@review.promotion.environment.name} changed after the request.
        Nobody can approve this promotion now. Ask for the promotion again.
      </.notice>

      <.notice :if={@review.assistants_changed} id="assistants-in-force-changed">
        What {@review.promotion.application.name} opens to AI assistants in {@review.promotion.environment.name} changed after the request.
        Nobody can approve this promotion now. Ask for the promotion again.
      </.notice>

      <.notice :if={@review.ei_export && @review.ei_export.changed} id="ei-export-in-force-changed">
        What {@review.promotion.application.name} lets out to recipients in {@review.promotion.environment.name} changed after the request.
        Nobody can approve this promotion now. Ask for the promotion again.
      </.notice>

      <.notice :if={@review.refusals != []} id="production-refusals">
        {@review.promotion.environment.name} does not accept this candidate now, for these reasons:
        <span :for={refusal <- @review.refusals} class="block">{refusal}</span>
      </.notice>

      <.notice
        :if={@review.promotion.state == :requested and not @review.candidate_active}
        id="candidate-gone"
      >
        The candidate is no longer active. If a person tries to approve the promotion, EHOS
        withdraws it.
      </.notice>

      <.notice
        :if={@review.promotion.state == :requested and @review.requester_can_deploy == false}
        id="requester-cannot-deploy"
      >
        The person who asked for this promotion can no longer deploy in {@review.promotion.environment.name}. EHOS records the deployment as theirs, so nobody can
        approve it. Ask for the promotion again.
      </.notice>

      <.notice
        :if={@review.promotion.state == :requested and @review.self and @review.four_eyes}
        id="self-approval"
      >
        You deployed this candidate or asked for its promotion. Four eyes is on, so another person
        must approve it.
      </.notice>

      <.notice
        :if={@review.promotion.state == :approved and @review.promotion.self_approved}
        id="self-approved"
      >
        The person who deployed the candidate or asked for its promotion approved it. No second
        person approved it, because four eyes was off on this installation.
      </.notice>

      <.notice
        :if={@review.authority == "unchanged" and @review.promotion.state == :requested}
        id="authority-unchanged"
        data-state="requested"
      >
        <span data-tense="present">
          The candidate grants the same authority as the current version. An approval changes no
          one's authority in {@review.promotion.environment.name}.
        </span>
      </.notice>

      <.notice
        :if={@review.authority == "unchanged" and @review.promotion.state == :approved}
        id="authority-unchanged"
        data-state="approved"
      >
        <span data-tense="past">
          The candidate granted the same authority as the version that was current at the
          time of the request. The approval changed no one's authority in {@review.promotion.environment.name}.
        </span>
      </.notice>

      <%!-- #689: what follows is what approving it would have changed, against the version then. --%>
      <.notice
        :if={@review.promotion.state in [:refused, :withdrawn]}
        id="not-applied"
        data-state={@review.promotion.state}
      >
        This promotion was {@review.promotion.state}, so nothing changed in {@review.promotion.environment.name}. The lists below show what an approval would have
        changed.
      </.notice>

      <%!-- P-6, D-214, D-EI: each reason the right to register is needed, of those that hold. --%>
      <.notice
        :if={@review.register.needed and not @review.register.held}
        id="register-needed"
      >
        <span :if={authority_changes?(@review)} data-reason="authority">
          This promotion changes the authority of the application.
        </span>
        <span :if={ei_export_widens?(@review)} data-reason="ei-export">
          This promotion lets out personal values, or identifiers that left as pseudonyms, to recipients outside the installation.
        </span>
        To approve it, you also need the right to register the application in {@review.promotion.environment.name}. Ask for the role ehos.registrar there.
      </.notice>

      <%!-- D-EI: a personal value that starts to leave, or a value that leaves as it is where it was a pseudonym, widens authority (D-119). --%>
      <.notice :if={ei_export_widens?(@review)} id="ei-export-widens">
        With this promotion, personal values start to leave to recipients outside the
        installation, or identifiers that left as pseudonyms leave as they are. A personal value also
        starts to leave when another read model takes the place of its view. The changes for
        recipients below mark these values.
      </.notice>

      <%!-- #2246: what only an earlier deployment there hides, which the list of changes, against the newest, does not show opened. --%>
      <.notice
        :if={@review.assistants_opened_earlier != []}
        id="assistants-opened-earlier"
      >
        This promotion opens {Enum.join(@review.assistants_opened_earlier, ", ")} to AI assistants.
        An earlier deployment in {@review.promotion.environment.name} hides them. If the newer deployments fail, that deployment is current again. The list of changes compares with the newest deployment only, so it does not show them.
      </.notice>

      <%!-- #689: told of a promotion that waits or put its version in force, not of one that did not. --%>
      <.notice
        :if={
          (@review.promotion.state in [:requested, :approved] and @review.described) &&
            @review.described.grants_changed != []
        }
        id="grants-changed"
        data-state={@review.promotion.state}
      >
        <span data-tense={tense(@review.promotion.state)}>
          These capabilities {changes(@review.promotion.state, :plural)} their kind or who can use
          them. This {changes(@review.promotion.state, :singular)} what people can do in {@review.promotion.environment.name} through a role that holds them:
        </span>
        <.redescribed changes={@review.described.grants_changed} />
      </.notice>

      <.list>
        <:item title="State">{@review.promotion.state}</:item>
        <%!-- #764: where to try the candidate, beside the decision that says it does what was agreed. --%>
        <:item :if={@review.addresses != []} title="Try it">
          <a
            :for={{address, index} <- Enum.with_index(@review.addresses)}
            id={"review-address-#{index}"}
            href={address}
            target="_blank"
            rel="noopener noreferrer"
            class="block w-fit underline [overflow-wrap:anywhere]"
          >
            {String.replace_prefix(address, "https://", "")}
          </a>
        </:item>
        <%!-- A refusal's reason is the approver's; a withdrawal's says what withdrew it. --%>
        <:item
          :if={@review.promotion.reason}
          title={
            if(@review.promotion.state == :withdrawn,
              do: "Reason for the withdrawal",
              else: "Reason for the refusal"
            )
          }
        >
          <span
            id="review-reason"
            data-state={@review.promotion.state}
            class="whitespace-pre-line break-words"
          >
            {@review.promotion.reason}
          </span>
        </:item>
        <:item title="Image">
          <span id="review-image" class="font-mono text-xs break-all">
            {@review.promotion.image}
          </span>
        </:item>
        <:item title="Manifest">
          <span id="review-manifest" class="font-mono text-xs break-all">
            {@review.promotion.manifest_digest}
          </span>
        </:item>
        <%!-- D-129: where the candidate came from, read by whoever approves; what is approved is
        the image and manifest above. --%>
        <:item
          :if={origin?(@review.promotion.candidate)}
          title="Source"
        >
          <.origin id="review-source" deployment={@review.promotion.candidate} />
        </:item>
      </.list>

      <.list :if={@review.there?}>
        <:item title="Current version">
          <span id="review-in-force" class={@review.in_force && "font-mono text-xs break-all"}>
            {@review.in_force || "none"}
          </span>
        </:item>
        <:item
          :if={@review.promotion.state != :requested}
          title={"Version in #{@review.promotion.environment.name} at the request"}
        >
          <span
            id="review-in-force-asked"
            class={@review.promotion.in_force_digest && "font-mono text-xs break-all"}
          >
            {@review.promotion.in_force_digest || "none"}
          </span>
        </:item>
        <%!-- D-146: what the candidate changes in production's code, on GitHub, from the commits
        GitHub's token named for each; otherwise what is missing to compare them. --%>
        <:item :if={@review.compare} title="Code changes">
          <a
            :if={@review.compare.url}
            id="review-compare"
            href={@review.compare.url}
            class="underline"
            target="_blank"
            rel="noopener noreferrer"
          >
            Compare on GitHub
          </a>
          <span
            :if={!@review.compare.url}
            id="review-compare-missing"
            data-missing={Enum.join(@review.compare.missing, " ")}
            class="text-fg-secondary"
          >
            {compare_missing(@review.compare.missing)}
          </span>
          <%!-- D-146: the commits between, as the candidate's run stated them, never links: the
          comparison above is what a reader checks them against. --%>
          <%!-- GitHub's token named both commits: the same one is no run's word. --%>
          <p :if={@review.changes == []} id="review-changes-none" class="mt-2 text-xs">
            The candidate runs the same commit as production.
          </p>
          <div
            :if={@review.changes not in [nil, []]}
            id="review-changes"
            class="mt-2 text-xs text-fg-secondary"
          >
            <span class="font-mono uppercase tracking-[0.07em] text-[10px] text-fg-tertiary">
              Commits stated by the pipeline
            </span>
            <ol class="space-y-0.5">
              <li :for={change <- @review.changes} id={"review-change-#{change.commit}"}>
                <span class="font-mono">{String.slice(change.commit, 0, 12)}</span>
                <bdi :if={change.title}>{change.title}</bdi>
              </li>
            </ol>
          </div>
        </:item>
        <:item :if={not service?(@review)} title="Capabilities added">
          <.capability_list
            names={@review.diff.capabilities_added}
            capabilities={@review.described.capabilities}
          />
        </:item>
        <:item :if={not service?(@review)} title="Capabilities removed">
          <.capability_list
            names={@review.diff.capabilities_removed}
            capabilities={@review.described.capabilities}
          />
        </:item>
        <:item :if={not service?(@review)} title="Roles added">
          <.role_list roles={@review.described.roles_added} />
        </:item>
        <:item :if={not service?(@review)} title="Roles removed">
          {if @review.diff.roles_removed == [],
            do: "none",
            else: Enum.join(@review.diff.roles_removed, ", ")}
        </:item>
        <:item :if={not service?(@review)} title="Roles that gain capabilities">
          <.role_changes
            changes={@review.diff.roles_grown}
            verb="gains"
            capabilities={@review.described.capabilities}
          />
        </:item>
        <:item :if={not service?(@review)} title="Roles that lose capabilities">
          <.role_changes
            changes={@review.diff.roles_shrunk}
            verb="loses"
            capabilities={@review.described.capabilities}
          />
        </:item>
        <:item :if={not service?(@review)} title="Grant rules that widen">
          <span id="promotion-grants-widened">
            <.grant_changes changes={@review.diff.grants_widened} verb="may grant" />
          </span>
        </:item>
        <:item :if={not service?(@review)} title="Roles that others can grant, which give more">
          <span id="promotion-grantable-grown">
            <.grantable_changes changes={@review.described.grantable_grown} />
          </span>
        </:item>
        <:item :if={not service?(@review)} title="Grant rules that narrow">
          <.grant_changes changes={@review.diff.grants_narrowed} verb="may no longer grant" />
        </:item>
        <:item title="Hosts outside the installation added">
          <.host_list id="promotion-egress-added" hosts={@review.diff.egress_added} />
        </:item>
        <:item title="Hosts outside the installation removed">
          <.host_list id="promotion-egress-removed" hosts={@review.diff.egress_removed} />
        </:item>
        <:item :if={not service?(@review)} title="Events published added">
          <.publication_list
            id="promotion-publications-added"
            publications={@review.described.publications_added}
          />
        </:item>
        <:item :if={not service?(@review)} title="Events published removed">
          <.host_list id="promotion-publications-removed" hosts={@review.diff.publications_removed} />
        </:item>
        <:item :if={not service?(@review)} title="Events published that change">
          <.publication_changes
            id="promotion-publications-changed"
            changes={@review.diff.publications_changed}
          />
        </:item>
        <:item :if={not service?(@review)} title="Events subscribed to added">
          <.host_list id="promotion-subscriptions-added" hosts={@review.diff.subscriptions_added} />
        </:item>
        <:item :if={not service?(@review)} title="Events subscribed to removed">
          <.host_list
            id="promotion-subscriptions-removed"
            hosts={@review.diff.subscriptions_removed}
          />
        </:item>
        <:item :if={not service?(@review)} title="Labels, kinds and principals that change">
          <.redescribed changes={@review.described.redescribed} />
        </:item>
        <%!-- D-214: what the candidate changes for an AI assistant there, while it waits. --%>
        <:item
          :if={not service?(@review) and @review.assistants}
          title="Changes for AI assistants"
        >
          <.assistant_changes
            id="promotion-assistants"
            changes={@review.assistants}
            shown={assistants_shown(@assistants_all?)}
            show_all="assistants_all"
          />
        </:item>
        <%!-- D-EI: what the candidate lets out to recipients there, while it waits. --%>
        <:item
          :if={@review.ei_export && @review.ei_export.views == []}
          title="Changes for recipients"
        >
          <.ei_export_unchanged
            id="promotion-ei-export"
            export={@review.ei_export}
            environment={@review.promotion.environment.name}
          />
        </:item>
      </.list>

      <.ei_export_changes
        :if={@review.there? && @review.ei_export}
        id="promotion-ei-export"
        export={@review.ei_export}
        environment={@review.promotion.environment.name}
      />

      <%!-- D-141: a host it adds that is the installation's mail relay, which the approver should know. --%>
      <.notice :if={@review.mail_relay != []} id="promotion-mail-relay">
        {relay_said(@review.mail_relay)} the mail server of this installation. If the mail server
        accepts the server of the installation by its address, {@review.promotion.application.name} can send mail as any address in the company domain. This mail does not go through the mail
        agreement of {@review.promotion.application.name} or the audit record. Approve the promotion
        only if {@review.promotion.application.name} must do this. To close this path, make the mail
        relay require a user and refuse the server by its address.
      </.notice>

      <%!-- D-143: what its containers ask for; whether production has room is among its refusals. --%>
      <.notice :if={@review.compute} id="promotion-compute">
        The containers of the candidate {Compute.asked(@review.compute)}.
      </.notice>

      <p :if={not @review.there?} id="production-unseen" class="text-sm text-fg-tertiary">
        EHOS shows what the promotion changes in {@review.promotion.environment.name} only to a
        person who can deploy, register or approve there.
      </p>

      <%!-- #710: the decisions in a row; refusing opens its reason's form in their place. --%>
      <div
        :if={@review.promotion.state == :requested and not @refusing?}
        id="review-actions"
        class="flex flex-wrap items-center gap-2 pt-2"
      >
        <.button
          :if={@review.approvable?}
          variant="primary"
          id="approve"
          phx-click="approve"
          phx-value-id={@review.promotion.id}
        >
          Approve promotion
        </.button>
        <.button :if={@review.approve?} id="refuse-promotion" patch={@refuse_path}>
          Refuse promotion…
        </.button>
        <.button
          :if={@review.withdraw?}
          id="withdraw"
          phx-click="withdraw"
          phx-value-id={@review.promotion.id}
        >
          Withdraw request
        </.button>
      </div>

      <ul
        :if={@review.promotion.state == :requested and not @refusing?}
        id="review-actions-explained"
        class="list-disc space-y-1 pl-5 text-sm"
      >
        <li :if={@review.approvable?} id="approve-explained">
          If you approve, EHOS deploys this image to {@review.promotion.environment.name}. When the
          new deployment is active, it replaces the deployment that runs there now.
        </li>
        <li :if={@review.approve?} id="refuse-explained">
          If you refuse, this version does not go to {@review.promotion.environment.name}. Each
          person who can read the promotion sees your reason. You cannot undo a refusal. {if @review.candidate_active,
            do: "The candidate stays active.",
            else: "The candidate is no longer active."}
        </li>
        <li :if={@review.withdraw?} id="withdraw-explained">
          If you withdraw the request, nobody decides on it. {if @review.candidate_active,
            do: "You can ask for the promotion again.",
            else: "The candidate is no longer active, so nobody can ask for its promotion again."}
        </li>
      </ul>

      <.form
        :if={@refusing? and @review.promotion.state == :requested}
        for={@reason_form}
        id="refuse-form"
        phx-submit="refuse"
        class="max-w-xl space-y-3 pt-2"
      >
        <input type="hidden" name="promotion" value={@review.promotion.id} />
        <.input
          field={@reason_form[:reason]}
          type="textarea"
          label="Reason for the refusal"
          rows="3"
        />
        <div class="flex flex-wrap items-center gap-2">
          <.button id="refuse" type="submit">Refuse promotion</.button>
          <.button id="refuse-cancel" patch={@path}>Cancel</.button>
        </div>
      </.form>
    </section>
    """
  end

  # D-175: a utility service offers no capability or role, so its review shows none.
  defp service?(review), do: review.promotion.application.kind == :service

  defp service_callers?(%{named: named, others: others}), do: named != [] or others != nil

  # The words of the service's tab for a service agreement (`ServiceAgreements`), in its order.
  defp caller_state(%{agreed: true, asks: true, application_side: :waiting}),
    do: "agreed, waits for the application's side"

  defp caller_state(%{holds: true, deployed: true}), do: "agreed"
  defp caller_state(%{holds: true}), do: "agreed, service not deployed here"
  defp caller_state(%{agreed: true}), do: "agreed, no longer asked"
  defp caller_state(%{deployed: true}), do: "asks, not agreed"
  defp caller_state(_caller), do: "asks, service not deployed here"

  defp kind(:approved), do: :accent
  defp kind(:refused), do: :error
  defp kind(_state), do: :neutral

  # #705: the grants' sentence in its tense, past once approved, present while it waits.
  defp tense(:approved), do: "past"
  defp tense(:requested), do: "present"

  defp changes(:approved, _number), do: "changed"
  defp changes(:requested, :plural), do: "change"
  defp changes(:requested, :singular), do: "changes"

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: other

  @impl true
  def mount(_params, _session, socket) do
    # #805: every move of the application's deployments, its candidates' and production's, as the
    # application's page follows its open tab (D-65), and every decision on its promotions.
    :ok =
      if connected?(socket) do
        id = socket.assigns.application.id
        :ok = Deployments.subscribe({:application, id})
        Promotions.subscribe(id)
      else
        :ok
      end

    {:ok,
     socket
     |> assign(:review, nil)
     |> assign(:replacing, nil)
     |> assign(:breaking, nil)
     |> assign(:reason_form, reason_form())
     |> assign(:refusing?, false)
     |> assign(:review_read, nil)
     |> assign(:assistants_all?, false)
     |> assign(overview: nil, promotable: [], four_eyes: true)
     # D-235: the versions, and what the tab offers for each, as the tab Builds offered them; read
     # with the list, not for a promotion's page.
     |> assign(tabs: [], builds?: false, by_hand?: false, previews?: false)
     |> assign(builds: [], rows: [], build_refs: [], build_ref: nil, build_targets: :none)
     |> assign(:next_step, nil)
     |> assign(build_removable: MapSet.new(), build_removable_of: nil)
     |> assign(removing: nil, removing_id: nil, removal_refused: nil)}
  end

  # #2154: how many changes for AI assistants the review shows: the first twenty, or, once asked,
  # all of them.
  defp assistants_shown(true = _all?), do: nil
  defp assistants_shown(false = _all?), do: 20

  defp reason_form(reason \\ "", errors \\ []),
    do: Forms.form(%{reason: :string}, %{"reason" => reason}, as: :refusal, errors: errors)

  defp break_form(break, errors \\ []),
    do: Forms.form(%{reason: :string}, %{"reason" => break}, as: :breaking, errors: errors)

  # A break asked for from its form, or again as it replaces a waiting request (`phx-value-break`).
  # D-39: only text; anything else a crafted event sends is a reason left empty, which is refused.
  defp break_reason(%{"breaking" => %{"reason" => reason}}) when is_binary(reason), do: reason
  defp break_reason(%{"breaking" => _malformed}), do: ""
  defp break_reason(%{"break" => reason}) when is_binary(reason) or is_nil(reason), do: reason
  defp break_reason(%{"break" => _malformed}), do: ""
  defp break_reason(_params), do: nil

  # EhosWeb.Authorize let in someone who may read the application's promotions; one whose binding
  # went while the page was open is sent away.
  # #764: the lists are read where they are shown, on the list's page, each time it is shown; a
  # promotion's page reads its review instead.
  defp load(socket) do
    %{current_scope: scope, application: application, build_ref: ref} = socket.assigns

    # The listing of the builds first: a reader it refuses is recorded, as the API records them.
    # The commits each build stated before it are its promotion's to show, not the list's.
    with {:ok, builds} <- Builds.list(scope, application.name, ref: ref, commits: false),
         {:ok, refs} <- Builds.refs(scope, application.name),
         {:ok, overview} <- Promotions.overview(scope, application.name) do
      socket
      |> Tabs.assign_environments()
      |> Tabs.assign_frame()
      |> loaded(overview)
      |> assign(builds: builds, build_refs: refs)
      |> versions_read()
    else
      {:error, _reason} -> sent_away(socket)
    end
  end

  # A deployment's move or a decision changes no build and no ref: only what the overview reads, and
  # where each build runs, is read again; a build registered meanwhile shows on the list's next read.
  # A reader who lost the right is sent away before the overview records a refusal for each event
  # (D-145). A promotion's page reads its review instead.
  defp again(%{assigns: %{live_action: :show}} = socket), do: socket

  defp again(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    with true <- Builds.readable?(scope, application),
         {:ok, overview} <- Promotions.overview(scope, application.name) do
      socket |> loaded(overview) |> versions_read()
    else
      _refused -> sent_away(socket)
    end
  end

  defp sent_away(socket) do
    socket
    |> put_flash(
      :error,
      "You can no longer read the promotions of #{socket.assigns.application.name}."
    )
    |> push_navigate(to: ~p"/")
  end

  # D-235: the rows, from the builds the list last read, and what the tab offers for each.
  defp versions_read(socket) do
    socket =
      socket
      |> assign(:build_targets, build_targets(socket))
      |> build_removable()

    rows =
      Versions.rows(socket.assigns.builds,
        ref: socket.assigns.build_ref,
        running: builds_running(socket),
        overview: socket.assigns.overview
      )

    next_step =
      NextStep.step(rows, socket.assigns.overview,
        targets: socket.assigns.build_targets,
        promotable: socket.assigns.promotable
      )

    assign(socket, rows: rows, next_step: next_step)
  end

  defp loaded(socket, overview) do
    %{current_scope: scope, application: application} = socket.assigns

    promotable = NextStep.promotable(scope, application, overview)

    # A notice about a request that no longer waits would offer to replace nothing.
    {socket, replacing} =
      case socket.assigns.replacing do
        nil ->
          {socket, nil}

        %{waiting: id} = replacing ->
          if Enum.any?(overview.waiting, &(&1.promotion.id == id)),
            do: {socket, %{replacing | requested_by: requested_by(overview, id)}},
            else: {dropped(socket, replacing), nil}
      end

    assign(socket,
      overview: overview,
      promotable: promotable,
      four_eyes: overview.four_eyes,
      replacing: replacing
    )
  end

  @impl true
  # #764: the address a review had below the list, in mail and bookmarks, leads to its own page.
  def handle_params(
        %{"promotion" => id} = params,
        _uri,
        %{assigns: %{live_action: :index}} = socket
      )
      when is_binary(id) do
    path =
      if params["refuse"] == "true",
        do: review_path(socket.assigns.application, id, refuse: true),
        else: review_path(socket.assigns.application, id)

    {:noreply, push_patch(socket, to: path, replace: true)}
  end

  def handle_params(%{"id" => id} = params, uri, %{assigns: %{live_action: :show}} = socket),
    do: reviewing(Map.put(params, "promotion", id), uri, socket)

  # #688: a form's address is not this tab's.
  def handle_params(%{"set" => set}, _uri, socket) when is_binary(set),
    do: {:noreply, Tabs.to_overview(socket)}

  def handle_params(params, _uri, socket) do
    ref = if params["ref"] in [nil, ""], do: nil, else: params["ref"]

    {:noreply,
     socket
     # The list keeps no review's title in the browser's tab (D-239).
     |> assign(review: nil, refusing?: false, build_ref: ref, page_title: nil)
     |> EnvironmentRemoval.cancel()
     |> load()}
  end

  # #710: a review just read, or just found unreadable (#730), before the patch that drops `refuse`,
  # is not read again.
  defp reviewing(%{"promotion" => id}, _uri, %{assigns: %{review_read: id}} = socket),
    do: {:noreply, assign(socket, review_read: nil, refusing?: false)}

  defp reviewing(%{"promotion" => id} = params, _uri, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case Promotions.review(scope, id, application.id) do
      {:ok, review} ->
        # The notice stays while its own link shows the request it would replace.
        replacing =
          if match?(%{waiting: ^id}, socket.assigns.replacing), do: socket.assigns.replacing

        # #710: `refuse` opens the refusal's form for whoever may refuse it while it waits; its
        # address, for anyone else, is the review's (#688).
        refusing? = params["refuse"] == "true" and refusable?(review)

        # #2154: all the changes for AI assistants, once asked for, stay shown on this review.
        all? =
          socket.assigns.assistants_all? and
            match?(%{promotion: %{id: ^id}}, socket.assigns.review)

        socket =
          assign(socket,
            page_title: "Review of a promotion · #{application.name}",
            review: review,
            assistants_all?: all?,
            reason_form: reason_form(),
            replacing: replacing,
            refusing?: refusing?,
            four_eyes: review.four_eyes
          )

        if Map.has_key?(params, "refuse") and not refusing?,
          do: {:noreply, to_review(socket, id)},
          else: {:noreply, socket}

      # #730: nothing of a review that cannot be read stays, nor `refuse` in its address.
      _other ->
        socket =
          socket
          |> assign(review: nil, replacing: nil, reason_form: reason_form(), refusing?: false)
          |> put_flash(:error, @no_such)

        # #764: a page with nothing to show leads back to the list, which says why.
        {:noreply, push_patch(socket, to: ~p"/applications/#{application.name}/promotions")}
    end
  end

  # The review's own address, which the patch does not read again.
  defp to_review(socket, id) do
    socket
    |> assign(:review_read, id)
    |> push_patch(to: review_path(socket.assigns.application, id))
  end

  defp refusable?(review), do: review.promotion.state == :requested and review.approve?

  @impl true
  def handle_event(
        "request",
        %{"candidate" => candidate, "environment" => environment} = params,
        socket
      )
      when is_binary(candidate) and is_binary(environment) do
    %{current_scope: scope, application: application} = socket.assigns
    replace = params["replace"]
    break = break_reason(params)

    case Promotions.request(scope, application.name, candidate, environment,
           replace: replace,
           break: break
         ) do
      {:ok, promotion} ->
        {:noreply,
         socket
         |> assign(:replacing, nil)
         |> assign(:breaking, nil)
         |> put_flash(
           :info,
           "You asked for a promotion of #{application.name} to #{environment}. " <>
             "It waits for approval."
         )
         |> push_patch(to: review_path(application, promotion.id))}

      # The notice names the waiting request's requester, which the list's reading fills in. Asked
      # from a promotion's page, it is shown on the list, whichever request it names (#764).
      {:error, {:already_requested, waiting}} when is_binary(waiting) ->
        socket =
          assign(socket, :replacing, %{
            candidate: candidate,
            environment: environment,
            waiting: waiting,
            requested_by: nil,
            # D-132: a break on purpose asked for again replacing it stays one.
            break: break
          })

        if socket.assigns.live_action == :show,
          do:
            {:noreply, push_patch(socket, to: ~p"/applications/#{application.name}/promotions")},
          else: {:noreply, again(socket)}

      # D-132: refused for the readers it breaks alone, it may be asked for as a break on purpose.
      {:error, {:would_be_refused, refusals}} = refused when socket.assigns.live_action != :show ->
        if Enum.all?(refusals, &Promotions.breaks_readers?/1),
          do:
            {:noreply,
             socket
             |> assign(:replacing, nil)
             |> assign(:breaking, %{
               candidate: candidate,
               environment: environment,
               refusals: refusals,
               form: break_form(break)
             })
             |> again()},
          else: refused_request(socket, refused)

      # The break's form stays, with what was written and why under it.
      {:error, :invalid_break_reason} when socket.assigns.breaking != nil ->
        {:noreply,
         update(
           socket,
           :breaking,
           &%{&1 | form: break_form(break, reason: said(:invalid_break_reason))}
         )}

      {:error, reason} ->
        refused_request(socket, {:error, reason})
    end
  end

  def handle_event("approve", %{"id" => id}, socket) when is_binary(id) do
    case Promotions.approve(socket.assigns.current_scope, id) do
      {:ok, promotion} ->
        {:noreply,
         reviewed(
           socket,
           id,
           {:info,
            "You approved the promotion of #{socket.assigns.application.name}. " <>
              "The deployment in production is #{promotion.deployment.state}."}
         )}

      {:error, reason} ->
        {:noreply, reviewed(socket, id, {:error, reason})}
    end
  end

  def handle_event("refuse", %{"promotion" => id} = params, socket) when is_binary(id) do
    reason =
      case params do
        %{"refusal" => %{"reason" => reason}} -> reason
        _none -> nil
      end

    case Promotions.refuse(socket.assigns.current_scope, id, reason) do
      # The form stays, with what was written, to be shortened or filled, and why beside it.
      {:error, :invalid_reason} ->
        {:noreply,
         assign(socket, :reason_form, reason_form(reason, reason: said(:invalid_reason)))}

      {:ok, _refused} ->
        {:noreply,
         socket
         |> put_flash(:info, "You refused the promotion of #{socket.assigns.application.name}.")
         |> back_to_review(id)}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, said(reason)) |> back_to_review(id)}
    end
  end

  def handle_event("withdraw", %{"id" => id}, socket) when is_binary(id) do
    case Promotions.withdraw(socket.assigns.current_scope, id) do
      {:ok, _withdrawn} ->
        {:noreply,
         reviewed(
           socket,
           id,
           {:info, "You withdrew the request to promote #{socket.assigns.application.name}."}
         )}

      {:error, reason} ->
        {:noreply, reviewed(socket, id, {:error, reason})}
    end
  end

  # #2154: the review sends the first changes for AI assistants on each event, and all of them once
  # the person asks.
  def handle_event("assistants_all", _params, socket),
    do: {:noreply, assign(socket, :assistants_all?, true)}

  def handle_event("filter_builds", params, socket) do
    query =
      case params["ref"] do
        ref when is_binary(ref) and ref != "" -> [ref: ref]
        _every -> []
      end

    {:noreply,
     push_patch(socket,
       to: ~p"/applications/#{socket.assigns.application.name}/promotions?#{query}"
     )}
  end

  # #1221: the typed removal of an ephemeral environment a version runs in, opened under the list,
  # for one the reader may remove, as EhosWeb.EnvironmentComponents draws it; the removal itself is
  # decided again, as on the Environments page.
  def handle_event("choose_removal", %{"name" => name}, socket) when is_binary(name),
    do: {:noreply, EnvironmentRemoval.choose(socket, name, offered_id(socket, name))}

  # A crafted event, with no name or one that is not text, opens nothing.
  def handle_event(action, _params, socket) when action in ["choose_removal", "cancel_removal"],
    do: {:noreply, EnvironmentRemoval.cancel(socket)}

  # Only one this tab offers; the tab opens again on the list.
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
         |> push_navigate(to: ~p"/applications/#{application.name}/promotions")}

      {:confirm, name, said} ->
        {:noreply, assign(socket, :removal_refused, {name, said})}

      # Who may remove what is asked again, for a right lost or an environment gone meanwhile.
      {:refused, said} ->
        {:noreply, socket |> put_flash(:error, said) |> versions_again()}
    end
  end

  # Anything else a client sends names nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  # #805: a deployment of the application moved, by the poller or a decision, or something was
  # decided on its promotions. The list, its way to production with it, or the review open, is read
  # again: a candidate superseded withdraws its promotion by its move alone.
  # #1221: a deployment's move changes which version runs where, and so what each offers.
  def handle_info({Deployments, _what, _it}, %{assigns: %{live_action: :index}} = socket),
    do: {:noreply, versions_again(socket)}

  def handle_info({Promotions, _what, _it}, %{assigns: %{live_action: :index}} = socket),
    do: {:noreply, again(socket)}

  def handle_info({module, _what, _it}, %{assigns: %{review: %{} = open}} = socket)
      when module in [Deployments, Promotions] do
    %{current_scope: scope, application: application} = socket.assigns
    id = open.promotion.id

    case Promotions.review(scope, id, application.id) do
      # A refusal's form open on a promotion that no longer waits closes with its address (#711).
      {:ok, review} ->
        refusing? = socket.assigns.refusing? and refusable?(review)

        {:noreply,
         socket
         |> left_refusal(id, refusing?)
         |> assign(review: review, four_eyes: review.four_eyes, refusing?: refusing?)}

      # Someone who may no longer read the promotions is sent away, as from the list.
      {:error, :forbidden} ->
        {:noreply,
         socket
         |> put_flash(:error, "You can no longer read the promotions of #{application.name}.")
         |> push_navigate(to: ~p"/")}

      # A promotion gone says so on the next decision, or reading of its address.
      {:error, _not_found} ->
        {:noreply, socket}
    end
  end

  def handle_info({module, _what, _it}, socket) when module in [Deployments, Promotions],
    do: {:noreply, socket}

  # #1221: the list read again, with the environments, so one removed meanwhile is offered no more;
  # a typed removal open for an environment no longer offered closes.
  defp versions_again(socket) do
    socket =
      socket
      |> Tabs.assign_environments()
      |> assign(:build_removable_of, nil)
      |> again()

    # The refusal under its field stays while the same removal stays open, of the environment the
    # tab showed: one made since under its name is not it (#1255).
    if still_offered?(socket),
      do: socket,
      else: EnvironmentRemoval.cancel(socket)
  end

  defp still_offered?(%{assigns: %{removing: name, removing_id: id}} = socket),
    do: name != nil and offered_id(socket, name) == id

  # Back to the review, which its address reads again (#710).
  defp back_to_review(socket, id),
    do: push_patch(socket, to: review_path(socket.assigns.application, id))

  # After a decision, what it said and its review read again. One that did not decide leaves the
  # promotion waiting, so a refusal's form open on it stays, with what was written and at its
  # address (#730).
  defp reviewed(socket, id, said) do
    %{current_scope: scope, application: application} = socket.assigns

    review =
      case Promotions.review(scope, id, application.id) do
        {:ok, review} -> review
        {:error, _reason} -> nil
      end

    # The form stays only on the promotion it was opened on, by the id read rather than the one
    # sent, whatever its case; a crafted decision on another does not carry it there.
    refusing? =
      socket.assigns.refusing? and review != nil and
        match?(%{promotion: %{id: open}} when open == review.promotion.id, socket.assigns.review) and
        refusable?(review)

    socket
    |> told(said, review)
    |> left(id, refusing?, review)
    |> assign(review: review, replacing: nil, refusing?: refusing?)
    |> again()
  end

  # #764: a promotion's page whose review is gone after a decision leads to the list, which says
  # so, or sends away someone who may no longer read it; otherwise the refusal's form closes as
  # its address does (#711).
  defp left(%{assigns: %{live_action: :show}} = socket, _id, _refusing?, nil),
    do:
      socket
      |> assign(:reason_form, reason_form())
      |> push_patch(to: ~p"/applications/#{socket.assigns.application.name}/promotions")

  defp left(socket, id, refusing?, _review), do: left_refusal(socket, id, refusing?)

  # #730: a review that cannot be read says so after what the decision said, not in its place,
  # unless the decision found no such promotion either.
  defp told(socket, {:error, :not_found}, _review),
    do: put_flash(socket, :error, said(:not_found))

  defp told(socket, {:error, reason}, nil),
    do: put_flash(socket, :error, said(reason) <> " " <> @no_such)

  defp told(socket, {:error, reason}, _review), do: put_flash(socket, :error, said(reason))

  defp told(socket, {:info, message}, nil),
    do: socket |> put_flash(:info, message) |> put_flash(:error, @no_such)

  defp told(socket, {:info, message}, _review), do: put_flash(socket, :info, message)

  # #711: a decision that closes the refusal's open form closes its address with it; the review,
  # just read or found unreadable, is not read again by the patch.
  defp left_refusal(%{assigns: %{refusing?: true}} = socket, id, false),
    do: socket |> assign(:reason_form, reason_form()) |> to_review(id)

  defp left_refusal(socket, _id, _refusing?), do: socket

  # A request just refused as already asked, whose waiting request was decided before the list was
  # read, says so rather than nothing; one shown before and decided since goes quietly.
  defp dropped(socket, %{requested_by: nil}),
    do:
      put_flash(
        socket,
        :info,
        "Another person decided the waiting request before you replaced it. " <>
          "Ask for the promotion again."
      )

  defp dropped(socket, _shown), do: socket

  defp requested_by(overview, id) do
    Enum.find_value(overview.waiting, &(&1.promotion.id == id && &1.requested_by))
  end

  defp refused_request(socket, {:error, reason}),
    do:
      {:noreply,
       socket
       |> assign(:replacing, nil)
       |> assign(:breaking, nil)
       |> put_flash(:error, said(reason))
       |> again()}

  defp review_path(application, id),
    do: ~p"/applications/#{application.name}/promotions/#{id}"

  defp review_path(application, id, refuse: true),
    do: ~p"/applications/#{application.name}/promotions/#{id}?#{[refuse: true]}"

  defp said(:would_be_refused),
    do: "Production does not accept this candidate. Ask again to see the reasons."

  defp said({:would_be_refused, refusals}),
    do:
      "Production does not accept this candidate, for these reasons: #{Enum.join(refusals, "; ")}."

  # D-237: with the prefixes the installation allows, as EHOS's API says it.
  defp said(:image_not_allowed), do: Ehos.Installation.image_refusal()

  defp said(reason) do
    sentence = Promotions.summary(reason)
    String.capitalize(String.first(sentence)) <> String.slice(sentence, 1..-1//1) <> "."
  end

  defp relay_said([host]), do: "#{host} is"
  defp relay_said(hosts), do: Enum.join(hosts, ", ") <> " are"

  # D-146: why the review gives no comparison, as `Ehos.Promotions.review/3` names it.
  defp compare_missing(["same_repository"]),
    do:
      "EHOS cannot compare the code. Production and the candidate come from different " <>
        "repositories."

  defp compare_missing(["in_force_unknown" | candidate]) do
    "EHOS cannot compare the code. EHOS does not know which deployment production ran at the " <>
      "time of the request." <>
      if(candidate == [], do: "", else: " The candidate names no commit from the GitHub token.")
  end

  defp compare_missing(missing) do
    parts =
      Enum.map(missing, fn
        "in_force" -> "the deployment in production"
        "candidate" -> "the candidate"
      end)

    "EHOS cannot compare the code. #{String.capitalize(Enum.join(parts, " and "))} " <>
      "#{if length(parts) > 1, do: "name", else: "names"} no commit from the GitHub token."
  end

  # P-6, D-214: another authority, or a capability opened to an assistant, needs the right to
  # register; D-EI: so does a value that widens what leaves to recipients.
  defp authority_changes?(%{authority: "changed"}), do: true
  defp authority_changes?(%{diff: %{capabilities_opened: [_ | _]}}), do: true
  defp authority_changes?(_review), do: false

  defp ei_export_widens?(%{ei_export: %{widens: widens}}), do: widens
  defp ei_export_widens?(_review), do: false
end

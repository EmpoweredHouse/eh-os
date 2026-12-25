defmodule EhosWeb.DeployLive do
  @moduledoc """
  Deploys an application's image, by digest, with its `ehos.manifest/v2` or later, to an
  environment that is not a production one (D-52), as `POST /api/v1/deployments` does. Production
  is reached only by promoting a candidate deployed here (`EhosWeb.PromotionsLive`).

  The person chooses one of the environments their `ehos.application.deploy` reaches, but
  production, names the
  image and pastes or uploads the manifest. `Ehos.Review.preview/4` then shows what the
  deployment would do: the application, both digests, what its authority adds and takes away
  against the version in force, whether that also needs `ehos.application.register`, each need's
  binding, and every reason it would be refused. Only a preview with no refusals can be confirmed,
  and what is deployed is what was shown: the document and the image are kept on the server, and
  the decision is refused when another version, or another assistant document, has come into
  force since, or a deployment decided since may put another document in force (`in_force:`,
  `assistant_in_force:`, `in_force_deployment:`). Every
  refusal of the decision is recorded; an allowed preview is not.

  With `?application=<name>`, from the application's page, the environments offered are those the
  application may be deployed to: its own ephemeral ones and those of no application. The page
  chooses none, unless `?environment=<name>` names one of them.

  With `?application=<name>&build=<id>`, from the application's Promotions tab, it deploys that build
  (D-146): the build is shown in place of the image and the manifest, which are its own, to someone
  who may read the application's builds; the environments offered are the application's own
  ephemeral ones; the preview is of the build's manifest, and confirming deploys the build by its
  id (`Ehos.Deployments.deploy_build/5`), with the same `in_force:`, `assistant_in_force:` and
  `in_force_deployment:`.

  For a build, a person who may make an ephemeral environment of its application can choose a new
  one: its name and environment template, with the template's defaults, and whether it takes the
  role bindings and people agreement the template holds for the application. Previewing then
  makes it (`Ehos.EnvironmentLifecycle.create_ephemeral/2`), and confirming deploys to it: two
  decisions, each recorded, and the environment stays if the deployment is refused. At the count,
  the page lists the environments that hold it, each with its Remove where the person may remove
  it. The page says before a deployment confirms that it withdraws a promotion waiting for a
  candidate there, and that a pull request's pipeline may deploy over, or remove, an environment
  named `<application>-pr-<n>`.

  As on `EhosWeb.EhosYamlLive`, pasting and uploading are two forms, so that choosing a file does
  not send the pasted text with it: a message over the websocket is at most 256 KiB, and a larger
  manifest is uploaded.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.application.deploy", scope: :anywhere

  import EhosWeb.CapabilityComponents
  import EhosWeb.EnvironmentComponents, only: [at_count: 1, removal: 1]
  import EhosWeb.SourceComponents

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml.{Compute, Mail}
  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Ephemeral, Templates}
  alias Ehos.People.Parts
  alias Ehos.Promotions
  alias Ehos.Resources
  alias Ehos.Review
  alias EhosWeb.Authorize
  alias EhosWeb.EnvironmentRemoval
  alias EhosWeb.EnvironmentsLive
  alias EhosWeb.Forms
  alias EhosWeb.Objects
  alias EhosWeb.PeopleParts
  alias EhosWeb.Plugs.EarlierAddresses

  # The choice of a new ephemeral environment: no environment's name holds a colon.
  @new ":new"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <%!-- D-223: under the tab Promotions of the application that the address names, for whoever
           may open it. --%>
      <%= if @object do %>
        <.object_header title={@object.title} path={[{"Applications", ~p"/applications"}]} />
        <.object_tabs tabs={@object.tabs} active="promotions" />
      <% end %>
      <.header>
        Deploy
        <:subtitle>
          Deploy an image of an application to an environment that is not production. EHOS checks
          the deployment first. It shows what changes before anything reaches the cluster.
          <.docs_link path="architecture/operation/deployment-lifecycle.md">
            A deployment and its lifecycle
          </.docs_link>
          <.docs_link path="manifest.md">The application manifest</.docs_link>
        </:subtitle>
      </.header>

      <p id="production-by-promotion" class="text-sm text-fg-secondary">
        Only a promotion deploys to production. Deploy a candidate to an ephemeral environment of
        its application, and try it there. Then promote it on the page of the application.
      </p>

      <p :if={@environments == [] and not @new.offered?} id="no-environments" class="text-sm">
        {no_environment(@build, @named)}
      </p>

      <.form
        :if={@environments != [] or @new.offered?}
        for={@form}
        id="deploy-form"
        phx-change="validate"
        phx-submit="preview"
        class="space-y-4"
      >
        <.input
          field={@form[:environment]}
          type="select"
          label="Environment"
          prompt="Choose an environment"
          options={environment_options(@environments, @new)}
        />
        <%= if @new.offered? and @form.params["environment"] == new_choice() do %>
          <.input
            field={@form[:new_name]}
            type="text"
            label="Name of the new environment"
            autocomplete="off"
            spellcheck="false"
          />
          <p id="deploy-new-name-help" class="-mt-1 text-[13px] text-fg-secondary">
            EHOS creates the ephemeral environment when you preview the deployment. It expires
            in {@new.hours} hours. Format: at most {@new.longest} characters, lowercase letters,
            digits and hyphens.
          </p>
          <.input
            field={@form[:template]}
            type="select"
            label="Environment template"
            options={@new.templates}
          />
          <.input
            field={@form[:template_entries]}
            type="checkbox"
            label="Give the role bindings and the people agreement of the environment template"
          />
          <p id="deploy-template-entries-help" class="-mt-1 text-[13px] text-fg-secondary">
            If you clear this, the environment never gets the role bindings or the people agreement
            that the environment template holds for the application. You cannot change this later.
          </p>
        <% end %>
        <.notice
          :if={@build && pull_request_environment?(elem(@build, 0), target(@form))}
          id="deploy-pull-request-environment"
        >
          {pull_request_said(target(@form))}
        </.notice>
        <.build :if={@build} id="deploy-build" build={elem(@build, 1)} />
        <.input
          :if={is_nil(@build)}
          field={@form[:image]}
          type="text"
          label="Image"
          placeholder="registry.example.com/billing@sha256:4f2a..."
          spellcheck="false"
          phx-debounce="blur"
          autocomplete="off"
          class="w-full input font-mono text-xs"
        />
        <p :if={is_nil(@build)} id="deploy-image-help" class="text-[13px] text-fg-secondary">
          Name the image by its digest. Format: &lt;registry&gt;/&lt;repository&gt;@sha256:&lt;digest&gt;.
        </p>
        <.input
          :if={is_nil(@build)}
          field={@form[:manifest]}
          type="textarea"
          label="Manifest"
          rows="12"
          spellcheck="false"
          phx-debounce="blur"
          class="w-full textarea font-mono text-xs"
        />
        <p :if={is_nil(@build)} id="deploy-manifest-help" class="text-[13px] text-fg-secondary">
          Paste the application manifest. Format: ehos.manifest/v2 or later.
        </p>
        <%!-- The one primary action: Preview, until there is a preview to deploy. --%>
        <.button
          variant={if(is_nil(@pending), do: "primary")}
          id="preview-pasted"
          phx-disable-with="Checking..."
        >
          {if @new.offered? and @form.params["environment"] == new_choice(),
            do: "Create environment and preview",
            else: "Preview deployment"}
        </.button>
      </.form>

      <.form
        :if={@environments != [] and is_nil(@build)}
        for={@upload_form}
        id="deploy-upload"
        phx-change="validate-upload"
        phx-submit="preview-upload"
      >
        <label for={@uploads.manifest.ref} class="label">Manifest file</label>
        <p class="text-[13px] text-fg-secondary">
          Upload the manifest instead of pasting it. Format: JSON.
        </p>
        <.live_file_input upload={@uploads.manifest} class="file-input" />
        <%= for entry <- @uploads.manifest.entries, error <- upload_errors(@uploads.manifest, entry) do %>
          <p class="text-[13px] text-error-ink">{upload_error(error)}.</p>
        <% end %>
        <.button id="preview-uploaded" phx-disable-with="Checking...">Preview file</.button>
      </.form>

      <section :if={@refused != []} id="deploy-refused" class="space-y-2">
        <.notice kind={:error}>
          <span :for={reason <- @refused} class="block">{reason}</span>
        </.notice>
      </section>

      <%!-- #1210: a row offers Remove; the typed confirmation opens under the table, not in the row. --%>
      <.at_count
        :if={@at_count}
        id="at-count"
        at_count={@at_count}
        removable={@removable}
        on_own_page={@on_own_page}
      >
        <.removal
          :if={@removing}
          id="at-count-removing"
          name={@removing}
          refused={EnvironmentsLive.refused_name(@removal_refused, @removing)}
        />
      </.at_count>

      <.preview :if={@pending} pending={@pending} />
    </Layouts.app>
    """
  end

  attr :pending, :map, required: true

  defp preview(assigns) do
    ~H"""
    <section id="deploy-preview" class="space-y-4">
      <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
        Deploy {@pending.preview.application} to {@pending.preview.environment.name}
      </h2>

      <.notice :if={@pending.withdraws?} id="deploy-withdraws-promotion">
        A promotion waits for the candidate in {@pending.preview.environment.name}. When this
        deployment is active, EHOS withdraws that promotion.
      </.notice>

      <.notice
        :if={
          pull_request_environment?(@pending.preview.application, @pending.preview.environment.name)
        }
        id="deploy-preview-pull-request"
      >
        {pull_request_said(@pending.preview.environment.name)}
      </.notice>

      <.notice :if={not @pending.preview.known} id="deploy-new-application">
        EHOS does not know {@pending.preview.application} yet. This deployment registers it, with
        this manifest as its first version.
      </.notice>

      <.notice :if={@pending.preview.authority == "unchanged"} id="deploy-authority-unchanged">
        This manifest grants the same capabilities as the current version. The deployment changes
        the authority of no person in {@pending.preview.environment.name}.
      </.notice>

      <.notice
        :if={@pending.preview.register.needed and @pending.preview.register.held}
        id="deploy-register-needed"
      >
        <span :if={@pending.preview.authority != "unchanged"}>
          This deployment changes the authority of {@pending.preview.application} in {@pending.preview.environment.name}.
        </span>
        <span :if={@pending.preview.diff.capabilities_opened != []}>
          This deployment opens these capabilities to an assistant in {@pending.preview.environment.name}: {Enum.join(
            @pending.preview.diff.capabilities_opened,
            ", "
          )}.
        </span>
        For this, you also need ehos.application.register there. You hold it.
      </.notice>

      <.notice :if={@pending.preview.described.grants_changed != []} id="deploy-grants-changed">
        These capabilities change their kind or the people who can use them. In {@pending.preview.environment.name}, this changes what each person with a role that holds them can do:
        <.redescribed changes={@pending.preview.described.grants_changed} />
      </.notice>

      <p
        :if={@pending.preview.diff.grants_widened != []}
        id="deploy-grants-widened"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        The grant rules of these roles widen in {@pending.preview.environment.name}. Each person with one of these roles can give access to more people, through the application:
        <.grant_changes changes={@pending.preview.diff.grants_widened} verb="may grant" />
      </p>

      <p
        :if={@pending.preview.described.grantable_grown != []}
        id="deploy-grantable-grown"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        These roles give more capabilities in {@pending.preview.environment.name}. Grant rules that do not change name these roles. Each person with a role that can grant them can give more than before, through the application:
        <.grantable_changes changes={@pending.preview.described.grantable_grown} />
      </p>

      <p
        :if={@pending.preview.diff.roles_grown != []}
        id="deploy-roles-grown"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        Each person with one of these roles in {@pending.preview.environment.name} gains capabilities:
        <.role_changes
          changes={@pending.preview.diff.roles_grown}
          verb="gains"
          capabilities={@pending.preview.described.capabilities}
        />
      </p>

      <.list>
        <:item title="Image">
          <span id="deploy-image" class="font-mono text-xs break-all">{@pending.image}</span>
        </:item>
        <:item title="Manifest">
          <span id="deploy-digest" class="font-mono text-xs break-all">
            {@pending.preview.digest}
          </span>
        </:item>
        <:item title="Authority">
          <span class="font-mono text-xs break-all">{@pending.preview.authority_digest}</span>
        </:item>
        <:item title="Current version">
          <span id="deploy-in-force" class="font-mono text-xs break-all">
            {@pending.preview.in_force || "none"}
          </span>
        </:item>
        <:item title="Capabilities added">
          <.capability_list
            names={@pending.preview.diff.capabilities_added}
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Capabilities removed">
          <.capability_list
            names={@pending.preview.diff.capabilities_removed}
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Roles added">
          <.role_list roles={@pending.preview.described.roles_added} />
        </:item>
        <:item title="Roles removed">{none_or(@pending.preview.diff.roles_removed)}</:item>
        <:item title="Labels, kinds and principals that change">
          <.redescribed changes={@pending.preview.described.redescribed} />
        </:item>
        <:item title="Roles that shrink">
          <.role_changes
            changes={@pending.preview.diff.roles_shrunk}
            verb="loses"
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Grant rules that narrow">
          <.grant_changes
            changes={@pending.preview.diff.grants_narrowed}
            verb="may no longer grant"
          />
        </:item>
        <:item title="Hosts outside the installation added">
          <.host_list id="deploy-egress-added" hosts={@pending.preview.diff.egress_added} />
        </:item>
        <:item title="Hosts outside the installation removed">
          <.host_list id="deploy-egress-removed" hosts={@pending.preview.diff.egress_removed} />
        </:item>
        <:item title="Events published added">
          <.publication_list
            id="deploy-publications-added"
            publications={@pending.preview.described.publications_added}
          />
        </:item>
        <:item title="Events published removed">
          <.host_list
            id="deploy-publications-removed"
            hosts={@pending.preview.diff.publications_removed}
          />
        </:item>
        <:item title="Events published that change">
          <.publication_changes
            id="deploy-publications-changed"
            changes={@pending.preview.diff.publications_changed}
          />
        </:item>
        <:item title="Events subscribed to added">
          <.host_list
            id="deploy-subscriptions-added"
            hosts={@pending.preview.diff.subscriptions_added}
          />
        </:item>
        <:item title="Events subscribed to removed">
          <.host_list
            id="deploy-subscriptions-removed"
            hosts={@pending.preview.diff.subscriptions_removed}
          />
        </:item>
      </.list>

      <.notice :if={@pending.preview.people} id="deploy-people">
        {people_said(@pending.preview)}
        <span :if={is_map_key(@pending.preview.people, :list)}><PeopleParts.answered_now /></span>
      </.notice>

      <%!-- D-141: a host that is the installation's mail relay, which the approver should know. --%>
      <.notice :if={relay_hosts(@pending.preview) != []} id="deploy-mail-relay">
        {relay_said(relay_hosts(@pending.preview))} this installation's mail server. If the mail server accepts the server of EHOS by its address, {@pending.preview.application} can send mail through it as any person in the domain of the company. That mail does not pass the mail agreement or the audit record. Deploy only if you intend this. To close this path, configure the mail server to require a user and to stop accepting the server by its address.
      </.notice>

      <.notice :if={@pending.preview.mail || @pending.preview.mail_in_force} id="deploy-mail">
        {mail_said(@pending.preview)}
      </.notice>

      <.notice id="deploy-compute">
        {compute_said(@pending.preview)}
      </.notice>

      <%!-- D-175: the utility services it asks to call, and what that waits for. --%>
      <.notice :if={@pending.preview.services != []} id="deploy-services">
        This deployment asks to call the utility services {Enum.join(@pending.preview.services, ", ")}. {@pending.preview.application} calls a utility service in {@pending.preview.environment.name} only while a service agreement for it holds there. A person who can deploy the utility service there gives the service agreement on the page of the service.
      </.notice>

      <.notice :if={@pending.preview.kind == :service} id="deploy-utility-service">
        {@pending.preview.application} is a utility service. It has no contract, and its manifest offers no role and no capability.
      </.notice>

      <section :if={@pending.preview.sign_in} id="deploy-sign-in" class="space-y-2">
        <.notice :if={@pending.preview.sign_in.adds} id="deploy-sign-in-added">
          This deployment signs people in to {@pending.preview.application} through EHOS. Its
          workload becomes a sign-in client in {@pending.preview.environment.name}.
        </.notice>

        <.table
          :if={@pending.preview.sign_in.applications != []}
          id="deploy-sign-in-applications"
          rows={@pending.preview.sign_in.applications}
          row_id={&"deploy-sign-in-app-#{&1.name}"}
        >
          <:col :let={other} label="Its pages call">
            <span class="font-mono">{other.name}</span>
            <.badge :if={other.new} kind={:neutral}>new</.badge>
          </:col>
          <:col :let={other} label="Credentials for it">
            <%= if other.agreed do %>
              agreed by its side
            <% else %>
              <span id={"deploy-sign-in-waits-#{other.name}"}>
                none until a person who can deploy {other.name} in {@pending.preview.environment.name} agrees
              </span>
            <% end %>
          </:col>
        </.table>
      </section>

      <.table
        :if={need_rows(@pending.preview) != []}
        id="deploy-needs"
        rows={need_rows(@pending.preview)}
        row_id={& &1.id}
      >
        <:col :let={need} label="Needs"><span class="font-mono">{need.need}</span></:col>
        <:col :let={need} label="Asks for"><span class="font-mono">{need.asks}</span></:col>
        <:col :let={need} label="Bound to">
          <%= case need.binding do %>
            <% {:bound, bound} -> %>
              {bound}
            <% {:refused, why} -> %>
              <span class="text-error-ink">{why}</span>
          <% end %>
        </:col>
      </.table>

      <section :if={@pending.preview.refusals != []} id="deploy-refusals" class="space-y-2">
        <.notice kind={:error}>
          EHOS would refuse this deployment, for {if length(@pending.preview.refusals) == 1,
            do: "this reason",
            else: "these reasons"}:
          <span :for={refusal <- @pending.preview.refusals} class="block">{refusal}</span>
        </.notice>
      </section>

      <%!-- The actions stay at the foot of the window while the preview scrolls, so that a person
      sees where to deploy without the preview losing its place above them. --%>
      <div
        id="deploy-actions"
        class="sticky bottom-0 z-10 flex flex-wrap items-center gap-x-4 gap-y-2 border-t border-line-faint bg-base-100 py-3"
      >
        <.button
          :if={@pending.preview.refusals == []}
          variant="primary"
          id="confirm-deploy"
          phx-click="deploy"
          phx-disable-with="Deploying..."
        >
          Deploy {@pending.preview.application}
        </.button>
        <.button id="cancel-deploy" phx-click="cancel">Cancel</.button>
        <span :if={@pending.preview.refusals == []} class="text-[13px] text-fg-tertiary">
          Read what changes above before you deploy.
        </span>
      </div>
    </section>
    """
  end

  @impl true
  # D-230: the deploy page of an application names it in its path, and an earlier address that
  # named it in the query, reached by a navigation inside the console, goes on to that path.
  def mount(%{"name" => name} = params, session, socket),
    do: open(params |> Map.delete("name") |> Map.put("application", name), session, socket)

  def mount(%{"application" => name} = params, _session, socket)
      when is_binary(name) and name != "",
      do: {:ok, push_navigate(socket, to: EarlierAddresses.new_address(["deploy"], params))}

  def mount(params, session, socket), do: open(params, session, socket)

  defp open(%{"application" => name, "build" => id} = params, session, socket)
       when is_binary(name) and is_binary(id) do
    case Builds.get(socket.assigns.current_scope, name, id) do
      {:ok, build} ->
        {:ok, socket} = open(Map.drop(params, ["application", "build"]), session, socket)

        # D-146: a build is deployed to its application's own ephemeral environments; production
        # is reached by promotion.
        environments =
          Enum.filter(
            socket.assigns.environments,
            &(&1.type == :ephemeral and &1.application_id == build.application_id)
          )

        application = Applications.get_application_by_name(name)
        new = new_environment(socket.assigns.current_scope, application)

        # The environment the address named, if it is one of these, or a new one where there is
        # none to choose.
        chosen = socket.assigns.form.params["environment"]
        chosen = Enum.find_value(environments, &(&1.name == chosen && chosen))

        chosen =
          if(is_nil(chosen) and environments == [] and new.offered?, do: @new, else: chosen)

        # What it stated of the commits before it is a promotion's to show, not this page's.
        build = %{build | stated: Map.delete(build.stated, "commits")}

        {:ok,
         socket
         |> assign(:object, object(socket, application))
         |> assign(:environments, environments)
         |> assign(:new, new)
         |> assign(
           :form,
           deploy_form(%{
             "environment" => chosen,
             "image" => "",
             "manifest" => "",
             "new_name" => suggested_name(name, build),
             "template" => new.default,
             "template_entries" => "true"
           })
         )
         |> assign(:build, {name, build})}

      # The name is the address's, so the sentence does not repeat it.
      {:error, _not_found_or_forbidden} ->
        {:ok,
         socket
         |> put_flash(
           :error,
           "The build does not exist, or you cannot read the builds of this application."
         )
         |> redirect(to: ~p"/deploy")}
    end
  end

  defp open(params, _session, socket) do
    scope = socket.assigns.current_scope
    named = application_name(params)
    application = named && Applications.get_application_by_name(named)
    environments = offered(scope, named, application)

    # "Deploy" on an application's page names the environment.
    chosen =
      case params do
        %{"environment" => name} when is_binary(name) -> name
        _none -> nil
      end

    chosen = Enum.find_value(environments, &(&1.name == chosen && chosen))

    {:ok,
     socket
     |> assign(:environments, environments)
     |> assign(:object, object(socket, application))
     |> assign(:named, named && {named, makes_ephemeral?(scope, application)})
     |> assign(:form, deploy_form(%{"environment" => chosen, "image" => "", "manifest" => ""}))
     |> assign(:upload_form, to_form(%{}))
     |> assign(:refused, [])
     |> assign(:pending, nil)
     |> assign(:build, nil)
     |> assign(:new, %{offered?: false, templates: [], default: nil, hours: nil, longest: nil})
     |> assign(:at_count, nil)
     |> assign(:removal_refused, nil)
     |> assign(removable: MapSet.new(), on_own_page: MapSet.new())
     |> assign(removing: nil, removing_id: nil)
     |> allow_upload(:manifest,
       accept: ~w(.json),
       max_entries: 1,
       max_file_size: Applications.max_manifest_bytes()
     )}
  end

  # Why the page offers no environment, and what to do.
  defp no_environment({name, _build}, _named),
    do:
      "#{name} has no ephemeral environment that you can deploy to, and you " <>
        "cannot make one here. Ask a person who manages role bindings for a role that " <>
        "grants ehos.application.deploy on #{name}. If the installation has no " <>
        "environment template, ask a person who manages environments to add one."

  defp no_environment(nil, nil),
    do:
      "There is no environment that you can deploy to. Ask a person who manages role " <>
        "bindings for a role that grants ehos.application.deploy."

  defp no_environment(nil, {name, true = _makes_ephemeral?}),
    do:
      "There is no ephemeral environment of #{name}, or of no application, that you can " <>
        "deploy to. To make one, deploy a build of #{name} from its Promotions tab."

  # An application EHOS does not know gets this sentence too, so it does not say which exist.
  defp no_environment(nil, {name, false}),
    do:
      "There is no ephemeral environment of #{name}, or of no application, that you can " <>
        "deploy to, and you cannot make one. Ask a person who manages role bindings for a " <>
        "role that grants ehos.application.deploy on #{name}. If the installation has no " <>
        "environment template, ask a person who manages environments to add one."

  defp makes_ephemeral?(_scope, nil), do: false
  defp makes_ephemeral?(scope, application), do: Environments.makes_ephemeral?(scope, application)

  # The name of the application that the address names, or nil.
  defp application_name(%{"application" => name}) when is_binary(name), do: name
  defp application_name(_params), do: nil

  # #2399: for an application the address names, the environments it may be deployed to. A name
  # EHOS does not know gets those of no application, so the list does not say whether it exists.
  defp offered(scope, nil = _named, _application), do: Deployments.environments(scope)
  defp offered(scope, _named, application), do: Deployments.environments(scope, application)

  # The frame of the application that the address names, with the tabs the reader may open, or
  # nil. The page itself stays open to whoever may deploy anywhere.
  defp object(socket, %Applications.Application{} = application) do
    {held, _socket} = Authorize.held(socket)
    Objects.application_object(socket.assigns.current_scope.person, held, application)
  end

  defp object(_socket, nil), do: nil

  @deploy_fields %{
    environment: :string,
    image: :string,
    manifest: :string,
    new_name: :string,
    template: :string,
    template_entries: :string
  }

  defp deploy_form(params, errors \\ []),
    do:
      Forms.form(@deploy_fields, params,
        as: :deployment,
        errors: errors,
        max_bytes: [manifest: Applications.max_manifest_bytes()]
      )

  # A refusal of one field is said under it while the form is shown; there is no preview to
  # confirm, and nothing else is said.
  defp refused_at(%{assigns: %{form: form}} = socket, field, sentence) do
    if field_shown?(socket.assigns, field),
      do:
        socket
        |> assign(:form, deploy_form(form.params, [{field, sentence}]))
        |> refused([]),
      else: refused(socket, [sentence])
  end

  defp field_shown?(%{environments: [], new: %{offered?: false}}, _field), do: false
  defp field_shown?(%{build: build}, field) when field in [:image, :manifest], do: is_nil(build)

  defp field_shown?(%{new: %{offered?: offered?}, form: form}, field)
       when field in [:new_name, :template],
       do: offered? and form.params["environment"] == @new

  defp field_shown?(_assigns, :environment), do: true
  defp field_shown?(_assigns, _field), do: false

  defp unrefused_at(%{assigns: %{form: form}} = socket, field) do
    kept =
      for other <- Map.keys(@deploy_fields),
          other != field,
          said <- Forms.errors(form, other),
          do: {other, said}

    assign(socket, :form, deploy_form(form.params, kept))
  end

  # For the template, where `@new` is the assign.
  defp new_choice, do: @new

  # D-156: a new ephemeral environment is offered to whoever may make one of the build's
  # application, from the installation's environment templates, the default chosen first.
  # The application removed since its build was read: nothing is offered.
  defp new_environment(_scope, nil),
    do: %{offered?: false, templates: [], default: nil, hours: nil, longest: nil}

  defp new_environment(scope, application) do
    templates =
      if Environments.makes_ephemeral?(scope, application),
        do: Templates.list_templates(),
        else: []

    default = Enum.find(templates, List.first(templates), & &1.default)

    %{
      offered?: templates != [],
      templates: Enum.map(templates, &{&1.name, &1.name}),
      default: default && default.name,
      hours: Ephemeral.settings().default_hours,
      longest: Resources.longest_environment_name()
    }
  end

  defp environment_options(environments, new) do
    existing = Enum.map(environments, &{"#{&1.name} (#{&1.type})", &1.name})
    if new.offered?, do: existing ++ [{"A new ephemeral environment", @new}], else: existing
  end

  # The name a new environment is offered: the pull request's own, as the template's pipeline
  # names a preview, or the commit's, or the application's.
  # The first name that fits what an environment's name and the schemas in it allow (D-63), whole:
  # a pull request's name cut short would be another pull request's. None when nothing fits.
  defp suggested_name(application, build) do
    longest = Resources.longest_environment_name()

    Enum.find(
      [named(application, build), "#{application}-try"],
      "",
      &(String.length(&1) <= longest)
    )
  end

  defp named(application, %{stated: %{"pull_request" => %{"number" => number}}})
       when is_integer(number),
       do: "#{application}-pr-#{number}"

  defp named(application, %{commit: commit}) when is_binary(commit),
    do: "#{application}-#{String.slice(commit, 0, 7)}"

  defp named(application, _build), do: "#{application}-try"

  # The environment the form names: the new one's name, or the one chosen.
  defp target(form) do
    case form.params["environment"] do
      @new -> String.trim(form.params["new_name"] || "")
      name -> name
    end
  end

  # D-110: `<application>-pr-<n>` is the name the template's pipeline gives a pull request's
  # preview. EHOS does not know whether a repository turned previews on, so it says so for each.
  defp pull_request_environment?(application, name) when is_binary(name),
    do: Regex.match?(~r/\A#{Regex.escape(application)}-pr-[0-9]+\z/, name)

  defp pull_request_environment?(_application, _name), do: false

  defp pull_request_said(name),
    do:
      "If the repository previews pull requests, the pipeline of a pull request deploys to " <>
        "#{name}. Its deployment replaces yours there and withdraws a promotion that waits for " <>
        "a candidate there. When the pull request closes, its pipeline can remove #{name}."

  @impl true
  # A preview is of what the form held: once it changes, there is nothing to confirm until the
  # next one.
  def handle_event("validate", params, socket) do
    fields = fields(params, socket.assigns.form.params)

    socket =
      if fields == socket.assigns.form.params,
        do: socket,
        else: assign(socket, :pending, nil)

    # A refusal of a field stays under it while the person corrects the form, as one of the
    # preview stays above it.
    kept =
      for field <- Map.keys(@deploy_fields),
          said <- Forms.errors(socket.assigns.form, field),
          do: {field, said}

    {:noreply, socket |> assign(:form, deploy_form(fields, kept)) |> unless_new(fields)}
  end

  # Another file chosen is not the one previewed.
  def handle_event("validate-upload", _params, socket) do
    case uploaded_entries(socket, :manifest) do
      {[], []} -> {:noreply, socket}
      _chosen -> {:noreply, assign(socket, :pending, nil)}
    end
  end

  def handle_event("preview", params, socket) do
    fields = fields(params, socket.assigns.form.params)
    socket = assign(socket, :form, deploy_form(fields))

    case socket.assigns.build do
      # D-156: the new environment first, as a decision of its own, then the preview there.
      {_name, _build} when :erlang.map_get("environment", fields) == @new ->
        {:noreply, make_then_preview(socket, fields)}

      # D-146: a build's own image and manifest.
      {_name, build} ->
        {:noreply, preview(socket, fields["environment"], build)}

      nil ->
        if String.trim(fields["manifest"]) == "",
          do:
            {:noreply, refused_at(socket, :manifest, "Paste the manifest, or upload it, first.")},
          else: {:noreply, preview_form(socket, fields["manifest"])}
    end
  end

  # D-146: a build's manifest is its own; a file uploaded beside it is not what would be deployed.
  def handle_event("preview-upload", _params, %{assigns: %{build: {_name, _build}}} = socket),
    do:
      {:noreply,
       refused(socket, ["A build has its own manifest, so EHOS does not use an uploaded file."])}

  # `path` is the temporary file LiveView wrote the upload to, never a path from the client, so
  # Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("preview-upload", _params, socket) do
    case uploaded_entries(socket, :manifest) do
      {[], []} ->
        {:noreply, refused(socket, ["Choose a manifest to upload first."])}

      # An entry refused, as too large for one, is never completed, and consuming it would raise.
      # It is cancelled, so that another file can be chosen; one still uploading is left to finish.
      {_completed, [_ | _] = pending} ->
        config = socket.assigns.uploads.manifest
        refused = Enum.filter(pending, &(upload_errors(config, &1) != []))

        message = unread_upload(Enum.flat_map(refused, &upload_errors(config, &1)))
        socket = Enum.reduce(refused, socket, &cancel_upload(&2, :manifest, &1.ref))
        {:noreply, refused(socket, [message])}

      # A file in the field's place: what was said under the field is no longer about what is
      # previewed; what was said of the other fields stays.
      {[_ | _], []} ->
        [document] =
          consume_uploaded_entries(socket, :manifest, fn %{path: path}, _entry ->
            {:ok, File.read!(path)}
          end)

        {:noreply, socket |> unrefused_at(:manifest) |> preview_form(document)}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :pending, nil)}

  # #1210: the typed confirmation that removes one of the environments that hold the count, for
  # one the person may remove.
  def handle_event("choose_removal", %{"name" => name} = params, socket) when is_binary(name) do
    shown = listed_id(socket, params)
    offered = if shown in socket.assigns.removable, do: shown
    {:noreply, EnvironmentRemoval.choose(socket, name, offered)}
  end

  # A crafted event, with no name or one that is not text, opens nothing.
  def handle_event(action, _params, socket) when action in ["choose_removal", "cancel_removal"],
    do: {:noreply, EnvironmentRemoval.cancel(socket)}

  # D-156: an environment that holds the count, freed by its name, as on its own page.
  def handle_event("remove_environment", params, socket) do
    %{current_scope: scope, at_count: at_count, removable: removable} = socket.assigns
    offered? = &(at_count != nil and MapSet.member?(removable, &1.id))

    # The environment of that name in the count as it was shown, never one made since (#1255).
    shown = listed_id(socket, params)

    case EnvironmentRemoval.remove(scope, params, offered?, shown) do
      {:removed, removed} ->
        {:noreply,
         socket
         |> freed([removed | gone(socket)])
         |> put_flash(
           :info,
           EnvironmentsLive.removed(removed) <> " Preview the deployment again."
         )}

      # The name typed is said wrong under its field.
      {:confirm, name, said} ->
        {:noreply, assign(socket, :removal_refused, {name, said})}

      # In the flash for an environment the page offers no Remove for, as only a crafted event
      # names, and for any other refusal.
      {:refused, said} ->
        {:noreply, refused_removal(socket, gone(socket), shown, said)}
    end
  end

  def handle_event("deploy", _params, %{assigns: %{pending: nil}} = socket),
    do:
      {:noreply, refused(socket, ["There is nothing to confirm. Preview the deployment first."])}

  def handle_event("deploy", _params, %{assigns: %{build: {name, build}}} = socket) do
    %{preview: preview} = socket.assigns.pending

    socket.assigns.current_scope
    |> Deployments.deploy_build(preview.environment, name, {:id, build.id},
      in_force: preview.in_force,
      assistant_in_force: preview.assistant_in_force,
      in_force_deployment: preview.in_force_deployment
    )
    |> deployed(socket, preview)
  end

  def handle_event("deploy", _params, socket) do
    %{image: image, document: document, preview: preview} = socket.assigns.pending
    environment = preview.environment

    socket.assigns.current_scope
    |> Deployments.deploy(environment, image, document,
      in_force: preview.in_force,
      assistant_in_force: preview.assistant_in_force,
      in_force_deployment: preview.in_force_deployment
    )
    |> deployed(socket, preview)
  end

  # A form's fields as strings, whatever an event sent. The new environment's name and template are
  # shown only while it is chosen, so a change that sends neither keeps what the form held.
  defp fields(params, held) do
    given =
      case params do
        %{"deployment" => %{} = given} -> given
        _other -> %{}
      end

    for key <- ~w(environment image manifest new_name template template_entries), into: %{} do
      case given[key] do
        value when is_binary(value) -> {key, value}
        nil when key in ~w(new_name template template_entries) -> {key, held[key] || ""}
        _other -> {key, ""}
      end
    end
  end

  # What held a count, and why it refused, are shown for a new environment, not for one that exists.
  defp unless_new(%{assigns: %{at_count: nil}} = socket, _fields), do: socket
  defp unless_new(socket, %{"environment" => @new}), do: socket

  defp unless_new(socket, _fields),
    do:
      socket
      |> assign(at_count: nil, removing: nil, removing_id: nil, removal_refused: nil)
      |> assign(:refused, [])

  defp make_then_preview(socket, fields) do
    {name, build} = socket.assigns.build

    attrs = %{
      "name" => String.trim(fields["new_name"]),
      "application" => name,
      "template" => fields["template"],
      "template_entries" => fields["template_entries"] != "false"
    }

    case EnvironmentLifecycle.create_ephemeral(socket.assigns.current_scope, attrs) do
      {:ok, environment} ->
        socket
        |> update(:environments, &Enum.sort_by(&1 ++ [environment], fn e -> e.name end))
        |> assign(at_count: nil, removing: nil, removing_id: nil)
        |> assign(:form, deploy_form(%{fields | "environment" => environment.name}))
        |> put_flash(
          :info,
          "You created the ephemeral environment #{environment.name}. It stays if you do not " <>
            "deploy to it, until it expires."
        )
        |> preview(environment.name, build)

      {:error, {code, at_count} = reason}
      when code in [:too_many_for_application, :too_many_ephemeral] ->
        socket
        |> refused([EnvironmentsLive.refusal(reason) | who_frees(code)])
        |> assign(at_count: at_count, removing: nil, removing_id: nil, removal_refused: nil)
        |> removable_again()

      {:error, :schema_too_long} ->
        refused_at(
          socket,
          :new_name,
          EnvironmentsLive.refusal({:schema_too_long, Resources.too_long_in(attrs["name"])})
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        not_made_said(socket, changeset)

      {:error, reason} ->
        refused(socket, [EnvironmentsLive.refusal(reason)])
    end
  end

  defp who_frees(:too_many_ephemeral),
    do: [
      "Other applications can hold ephemeral environments that you cannot remove. A person " <>
        "with the role ehos.platform_operator can remove any of them."
    ]

  defp who_frees(:too_many_for_application), do: []

  defp removable(scope, at_count),
    do: EnvironmentsLive.removable(scope, Enum.map(at_count.environments, & &1.environment))

  # A place is free: what held the count no longer does, and the environments removed are offered
  # no more.
  defp freed(socket, removed) do
    ids = MapSet.new(removed, & &1.id)
    offered? = socket.assigns.new.offered?

    socket
    |> update(:environments, &Enum.reject(&1, fn e -> e.id in ids end))
    |> update(:form, &Enum.reduce(removed, &1, fn e, form -> unchosen(form, e, offered?) end))
    |> assign(
      at_count: nil,
      removing: nil,
      removing_id: nil,
      removal_refused: nil,
      refused: [],
      pending: nil
    )
  end

  # #1244: of what held the count, those another person removed since it was shown.
  defp gone(%{assigns: %{at_count: nil}}), do: []

  defp gone(%{assigns: %{at_count: at_count}}) do
    existing = Environments.current_ids(Enum.map(at_count.environments, & &1.environment.id))
    for %{environment: e} <- at_count.environments, e.id not in existing, do: e
  end

  # The id of the listed environment a removal named, by the count as it was shown: one of that
  # name made since is not it.
  defp listed_id(%{assigns: %{at_count: %{environments: held}}}, %{"name" => name})
       when is_binary(name),
       do: Enum.find_value(held, &(&1.environment.name == name && &1.environment.id))

  defp listed_id(_socket, _params), do: nil

  # Nothing freed: who may remove which is asked again, for a right lost since the count was
  # shown, and the confirmation closes. One removed meanwhile, by another person, another tab or
  # its expiry, freed a place; the refusal is said beside it unless it was of that one.
  defp refused_removal(socket, [], _tried, said) do
    socket
    |> EnvironmentRemoval.cancel()
    |> removable_again()
    |> put_flash(:error, said)
  end

  defp refused_removal(socket, gone, tried, said) do
    socket =
      socket
      |> freed(gone)
      |> put_flash(
        :info,
        "#{names(gone)} no longer #{if match?([_], gone), do: "exists", else: "exist"}, " <>
          "so a place is free. Preview the deployment again."
      )

    if Enum.any?(gone, &(&1.id == tried)), do: socket, else: put_flash(socket, :error, said)
  end

  defp names(environments), do: Enum.map_join(environments, ", ", & &1.name)

  # Who may remove which of what holds the count, inline or on its own page (D-133).
  defp removable_again(%{assigns: %{at_count: nil}} = socket), do: socket

  defp removable_again(%{assigns: %{current_scope: scope, at_count: at_count}} = socket) do
    assign(socket,
      removable: removable(scope, at_count),
      on_own_page: on_own_page(scope, at_count)
    )
  end

  defp on_own_page(scope, at_count) do
    EnvironmentsLive.removable_on_own_page(
      scope,
      Enum.map(at_count.environments, & &1.environment)
    )
  end

  # The form no longer names an environment just removed: a new one is chosen in its place where
  # the page offers one, and none otherwise.
  defp unchosen(form, %Environment{name: name}, offered?) do
    case form.params do
      %{"environment" => ^name} = params ->
        deploy_form(%{params | "environment" => if(offered?, do: @new, else: "")})

      _other ->
        form
    end
  end

  # A name refused is said under it; anything else of the environment above the form.
  defp not_made_said(socket, %Ecto.Changeset{errors: errors} = changeset) do
    case Keyword.get_values(errors, :name) do
      [] ->
        refused(socket, [not_made(changeset)])

      names ->
        said = Enum.map_join(names, " ", &"The name #{Forms.message(&1)}.")
        others = Keyword.delete(errors, :name)
        socket = refused_at(socket, :new_name, said)

        if others == [],
          do: socket,
          else: update(socket, :refused, &(&1 ++ [not_made(%{changeset | errors: others})]))
    end
  end

  defp not_made(changeset) do
    said =
      Enum.map_join(changeset.errors, "; ", fn {field, error} ->
        "#{field} #{Forms.message(error)}"
      end)

    "EHOS did not create the environment: #{said}."
  end

  # The environment and the image the form names now.
  defp preview_form(socket, document) do
    %{form: form} = socket.assigns
    preview(socket, form.params["environment"], String.trim(form.params["image"]), document)
  end

  # D-146, D-214: a build's own image and manifest, with the assistant document it carries.
  defp preview(socket, name, build),
    do:
      preview(socket, name, build.image, build.manifest,
        assistant_document_id: build.assistant_document_id
      )

  defp preview(socket, name, image, document, opts \\ []) do
    %{environments: environments, current_scope: scope} = socket.assigns

    with {:environment, %{} = environment} <-
           {:environment, Enum.find(environments, &(&1.name == name))},
         {:image, true} <- {:image, Ehos.Cluster.pinned?(image)},
         # D-237: refused before the confirm, as the deployment would be.
         {:allowed, :ok} <- {:allowed, Ehos.Installation.image_allowed(image)},
         {:ok, preview} <- Review.preview(scope, environment, document, opts) do
      socket
      |> assign(:refused, [])
      |> assign(:pending, %{
        preview: preview,
        image: image,
        document: document,
        opts: opts,
        withdraws?: withdraws?(preview)
      })
    else
      {:environment, nil} ->
        refused_at(socket, :environment, "Choose an environment that you can deploy to.")

      {:image, false} ->
        refused_at(socket, :image, refusal(:invalid_image, name))

      {:allowed, {:error, :image_not_allowed, _details}} ->
        refused_at(socket, :image, refusal(:image_not_allowed, name))

      {:error, :forbidden} ->
        refused(socket, [refusal(:forbidden, name)])

      {:error, reasons} when is_list(reasons) ->
        refused(socket, reasons)
    end
  end

  defp refused(socket, reasons), do: socket |> assign(:refused, reasons) |> assign(:pending, nil)

  # D-105: a candidate superseded there no longer is one, and its waiting promotion is withdrawn.
  defp withdraws?(preview) do
    case Applications.get_application_by_name(preview.application) do
      nil -> false
      application -> Promotions.waiting_from?(application.id, preview.environment.id)
    end
  end

  # Whatever the decision did, what was previewed is confirmed no more: a second event decides
  # nothing.
  defp deployed({:ok, deployment}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :info,
       "You deployed #{preview.application} to #{preview.environment.name}. " <>
         "The deployment is #{deployment.state}."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, {:cluster_refused, _deployment}}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :error,
       "EHOS accepted the deployment, but the cluster did not accept its objects. " <>
         "The deployment failed. This page shows the answer of the cluster."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, {:superseded, _deployment}}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :error,
       "EHOS accepted a later deployment of #{preview.application} there first, so it did " <>
         "not record this one. Look at the current deployment before you deploy again."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, :changed}, socket, preview) do
    message =
      "The current version or the current assistant document in " <>
        "#{preview.environment.name} changed after the preview. Preview again."

    {:noreply, refused(socket, [message])}
  end

  defp deployed({:error, :forbidden}, socket, preview),
    do: {:noreply, refused(socket, [refusal(:forbidden, preview.environment.name)])}

  # D-146: a build removed, or no longer the one named, since it was previewed: there is nothing
  # left to preview again, and its application's builds say what there is.
  defp deployed({:error, reason}, %{assigns: %{build: {name, _build}}} = socket, _preview)
       when reason in [:build_not_found, :repository_required] do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :error,
       "The build no longer exists, so EHOS did not deploy it. Choose another build."
     )
     |> push_navigate(to: ~p"/applications/#{name}/promotions")}
  end

  defp deployed({:error, :not_found}, %{assigns: %{build: {name, _build}}} = socket, preview),
    do:
      {:noreply,
       refused(socket, [
         "#{preview.environment.name} or #{name} no longer exists. Reload the page."
       ])}

  defp deployed({:error, :not_found}, socket, preview),
    do: {:noreply, refused(socket, [refusal(:not_found, preview.environment.name)])}

  # The environment could not take it after all: something changed since the preview. The
  # refusal is said, and a new preview of the same shows what it would do now. The image and the
  # document were checked by the preview, so they are not what is refused.
  defp deployed({:error, reason}, socket, preview) do
    %{image: image, document: document, opts: opts} = socket.assigns.pending
    refused = refusal(reason, preview.environment.name)

    {:noreply,
     socket
     |> preview(preview.environment.name, image, document, opts)
     |> update(:refused, &[refused | &1])}
  end

  defp tab(preview),
    do: ~p"/applications/#{preview.application}/environments/#{preview.environment.name}"

  @doc """
  The sentence for a deployment to the environment named `environment` refused for `reason`: the
  page's, and EHOS's API's for the same reason (`EhosWeb.DeploymentController`).
  """
  @spec refusal(term(), String.t() | nil) :: String.t()
  def refusal(:invalid_image, _environment) do
    "The image has no valid digest. Name the image by its digest. Format: " <>
      "<registry>[:<port>]/<repository>@sha256:<64 hexadecimal digits>, in lowercase ASCII."
  end

  def refusal(:image_not_allowed, _environment), do: Ehos.Installation.image_refusal()

  def refusal(:forbidden, environment) do
    "You cannot deploy this application to #{environment}. Ask a person who manages role " <>
      "bindings for a role that grants ehos.application.deploy there. A manifest that changes " <>
      "the current roles also needs ehos.application.register."
  end

  def refusal(:not_found, environment),
    do: "#{environment} no longer exists. Choose another environment."

  def refusal(reason, _environment),
    do: "EHOS refused the deployment: #{Deployments.summary(reason)}."

  defp unread_upload([]),
    do: "The upload of the file is not complete. Preview it again in a moment."

  defp unread_upload([error | _]), do: upload_error(error) <> ". EHOS did not read the file."

  defp upload_error(:too_large),
    do: "The manifest is larger than #{div(Applications.max_manifest_bytes(), 1_048_576)} MiB"

  defp upload_error(:not_accepted), do: "The manifest must be a .json file"
  defp upload_error(:too_many_files), do: "Upload one manifest at a time"
  # Such as a temporary file LiveView could not write.
  defp upload_error(_other), do: "The upload of the file failed"

  # Each need as a row: a database with its binding (D-54), and each host outside the installation
  # the manifest names (D-135), bound to the application's own proxy in the environment.
  defp need_rows(preview) do
    databases =
      for need <- preview.needs do
        version = if need.asks.version, do: " #{need.asks.version}", else: ""

        %{
          id: "deploy-need-#{need.need}",
          need: need.need,
          asks: "#{need.asks.engine}#{version}",
          binding: need.binding
        }
      end

    # The operator gives the workload a proxy of its own in the environment that admits these hosts.
    # A row is named by its host and port, the host's dots as underscores, which no host has, so a
    # #id selector reaches it.
    hosts =
      for host <- preview.egress do
        %{
          id: "deploy-need-egress-#{String.replace(host.host, ".", "_")}-#{host.port}",
          need: "egress",
          asks: "#{host.host}:#{host.port} over TLS",
          binding:
            {:bound,
             "its own proxy in #{preview.environment.name}, once deployed, for a client that uses it"}
        }
      end

    databases ++ hosts
  end

  defp none_or([]), do: "none"
  defp none_or(names), do: Enum.join(names, ", ")

  # D-143: what its containers ask for, and whether the environment has room for it with a second
  # pod for its rollout; why not is among the refusals below.
  defp compute_said(%{compute: compute, room: %{fits: fits, whose: whose}} = preview) do
    asked =
      if compute,
        do: "Its containers #{Compute.asked(struct!(Compute, compute))}.",
        else: "Its containers take the defaults of #{preview.environment.name}."

    room =
      if fits,
        do: "It fits #{whose}, with room for its rollout.",
        else: "It does not fit #{whose}, as the refusals below say."

    asked <> " " <> room
  end

  # D-141: the hosts it reaches that are the installation's mail relay.
  defp relay_said([host]), do: "#{host} is"
  defp relay_said(hosts), do: Enum.join(hosts, ", ") <> " are"

  defp relay_hosts(preview),
    do: for(%{mail_relay: true} = host <- preview.egress, do: "#{host.host}:#{host.port}")

  # D-81, D-259: what the deployment asks of the people, against the deployments in force there.
  defp people_said(%{people: %{list: list} = people} = preview) do
    parts = %Parts{list: list, checks_capabilities: people.capabilities == :check}

    "This deployment asks to #{PeopleParts.said(parts)}. #{people_change(people, preview)} " <>
      "EHOS gives #{preview.application} a key to identify itself in " <>
      "#{preview.environment.name}. A person who manages people agrees to each part, or to " <>
      "less, on the People page."
  end

  defp people_said(%{people: %{removes: true}} = preview) do
    "#{people_in_force(preview)} asks to read people of the company, and this one does not. " <>
      "Once this deployment is active, #{preview.application} cannot read them."
  end

  # EHOS answers only `people: read` so far, so one that asks in parts ends what is read now.
  defp people_change(%{removes: true}, preview) do
    "#{people_in_force(preview)} asks with people: read, and this one does not. Once this " <>
      "deployment is active, #{preview.application} cannot read the people, also under a people " <>
      "agreement."
  end

  # The same list, in the form EHOS answers: nothing more is asked, but the reading starts.
  defp people_change(%{added: [], adds: true}, preview) do
    "#{preview.application} asks for this in #{preview.environment.name} now in the form of " <>
      "ehos.yaml/v9, which EHOS refuses for now. Once this deployment is active, " <>
      "#{preview.application} reads everyone in the company, if the people agreement there is " <>
      "for everyone."
  end

  defp people_change(%{added: []}, preview),
    do:
      "That is not more than #{preview.application} asks in #{preview.environment.name} now. " <>
        "A people agreement that holds there also covers this deployment, in the parts it gives."

  defp people_change(%{added: added}, preview) do
    said = Enum.map_join(added, " and ", &added_part/1)
    "New in #{preview.environment.name} with this deployment: #{said}."
  end

  # Each deployment there that is pending, activating or active counts, not only the newest (#2881).
  defp people_in_force(preview) do
    "A deployment of #{preview.application} that runs or starts in #{preview.environment.name}"
  end

  defp added_part(:list), do: "the list"
  defp added_part(:capabilities), do: "the check"

  # D-140: what the deployment asks of mail, against the deployments in force there, which the
  # authority digest does not show. A mail agreement bounds what is sent whatever is asked.
  # `mail_in_force` is the widest that those deployments ask together, so the words give it to the
  # application, never to one deployment: no single one may ask for all of it.

  defp mail_said(%{mail: nil, mail_in_force: in_force} = preview) do
    "This deployment asks to send no mail. Now, #{preview.application} asks in " <>
      "#{preview.environment.name} to #{Mail.asked(struct!(Mail, in_force))}. " <>
      "#{mail_counted(preview)} Once this deployment is active, the workload cannot send " <>
      "mail through EHOS."
  end

  defp mail_said(%{mail: mail, mail_in_force: nil, environment: environment}) do
    "This deployment asks to #{Mail.asked(struct!(Mail, mail))}. A person who manages mail " <>
      "must agree in #{environment.name}, on the Installation page. Through EHOS, the workload " <>
      "sends only what that mail agreement allows."
  end

  defp mail_said(%{mail: mail, mail_in_force: in_force} = preview) do
    now = "in #{preview.environment.name} now"
    asks_now = "what #{preview.application} asks #{now}"

    changes =
      Enum.reject(
        [
          level_change(in_force.level, mail.level, asks_now),
          domains_change(
            "It adds replies to",
            mail.reply_domains -- in_force.reply_domains,
            "which #{preview.application} does not ask for #{now}"
          ),
          domains_change(
            "It drops replies to",
            in_force.reply_domains -- mail.reply_domains,
            "which #{preview.application} asks for #{now}"
          )
        ],
        &is_nil/1
      )

    said = if changes == [], do: ["That is the same as #{asks_now}."], else: changes

    "This deployment asks to #{Mail.asked(struct!(Mail, mail))}. #{Enum.join(said, " ")} " <>
      "#{mail_counted(preview)} The mail agreement in #{preview.environment.name} still " <>
      "limits what the workload sends."
  end

  defp mail_counted(preview) do
    "EHOS counts together what each deployment of #{preview.application} that runs or starts " <>
      "in #{preview.environment.name} asks."
  end

  defp level_change(:internal, :external, asks_now),
    do: "That is wider than #{asks_now}: mail to people in EHOS's directory only."

  defp level_change(:external, :internal, asks_now),
    do: "That is narrower than #{asks_now}: mail to any address."

  defp level_change(_same, _level, _asks_now), do: nil

  defp domains_change(_verb, [], _now), do: nil

  defp domains_change(verb, domains, now),
    do: "#{verb} #{Enum.join(Enum.sort(domains), ", ")}, #{now}."
end

defmodule EhosWeb.ApplicationLive.Environment do
  @moduledoc """
  Shows the page of an environment of an application (`EhosWeb.ApplicationEnvironmentLive`): its
  logs and its landscape, the deployment in force and those before it (D-52, D-53), and the
  agreements the application's deployment there asks for: other applications' sign-in, the
  company's people and mail. Its secrets are on the tab Secrets
  (`EhosWeb.ApplicationLive.Secrets`).
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format
  import EhosWeb.SourceComponents

  alias Ehos.Applications.EhosYaml.Mail
  alias Ehos.Deployments
  alias Ehos.People.Parts
  alias EhosWeb.PeopleParts

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :logs?, :boolean, required: true, doc: "whether the reader may read its logs there"

  @doc """
  The environment's logs, for whoever may read them there, and its landscape: the actions in the
  line of the page of an environment. Both leave it, so their words say where they go (D-239).
  """
  @spec environment_links(map()) :: Phoenix.LiveView.Rendered.t()
  def environment_links(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center justify-end gap-4">
      <.link
        :if={@logs?}
        id="environment-logs"
        navigate={~p"/applications/#{@application.name}/logs?#{[environment: @environment.name]}"}
        class="inline-flex items-center gap-1 text-sm underline"
      >
        <.icon name="hero-queue-list" class="size-4" /> Logs, in the tab Logs
      </.link>

      <%!-- D-123 (#799): an environment whose tab shows is one whose landscape its reader may read;
      it opens at this application (#1079). --%>
      <.link
        id="environment-landscape"
        navigate={~p"/landscape?#{[environment: @environment.name, application: @application.name]}"}
        class="inline-flex items-center gap-1 text-sm underline"
      >
        <.icon name="hero-share" class="size-4" /> The landscape of {@environment.name}
      </.link>
    </div>
    """
  end

  attr :description, :any, required: true, doc: "how the landscape there describes it (#1079)"

  @doc """
  When the landscape of the environment describes the application by no graph document, why, and
  how a deployment describes it; nothing otherwise.
  """
  @spec landscape_note(map()) :: Phoenix.LiveView.Rendered.t()
  def landscape_note(assigns) do
    ~H"""
    <%!-- #1079: why its box there is one nothing describes, and how a deployment describes it. --%>
    <p
      :if={@description == :none}
      id="environment-landscape-undescribed"
      class="text-sm text-fg-secondary"
    >
      The active deployment here sent no graph documents. The landscape shows the application as a
      box with no description. To describe it, deploy with <code>ehosctl deploy --graph</code> for
      each document that <code>mix ehos_contract.graph --output-dir</code> writes. Or deploy a
      build that holds the documents.
    </p>
    <p
      :if={match?({:unread, _}, @description)}
      id="environment-landscape-undescribed"
      class="text-sm text-fg-secondary"
    >
      The active deployment here sent graph documents only of {unread_versions(@description)}.
      This installation does not read these versions. The landscape shows the application as a box
      with no description. The box gets a description when a deployment sends documents that this
      installation reads.
    </p>
    """
  end

  attr :id, :string, required: true
  attr :application, :map, required: true

  attr :places, :list,
    required: true,
    doc: "each environment the reader may see, with the deployment in force there or nil"

  attr :title, :string, required: true

  @doc """
  The environments of the application that the reader may see, production first, each with what
  runs there, its state and when an ephemeral one expires, and a link to its page.
  """
  @spec places(map()) :: Phoenix.LiveView.Rendered.t()
  def places(assigns) do
    ~H"""
    <.table_card id={@id} title={@title} count={length(@places)}>
      <:description>
        Where {@application.name} runs that you can see: production first, then the ephemeral
        environments. Open an environment to see what is deployed there and what it agreed to.
      </:description>
      <:empty>
        No environments that you can see. An environment shows here when a person deploys {@application.name} to it, or when a person gives you a role binding in one.
      </:empty>
      <.table id={"#{@id}-list"} rows={@places} row_id={&"#{@id}-#{&1.environment.name}"}>
        <:col :let={row} label="Environment">
          <.link
            navigate={~p"/applications/#{@application.name}/environments/#{row.environment.name}"}
            class="font-mono underline"
          >
            {row.environment.name}
          </.link>
          <span class="block font-mono text-[10px] uppercase tracking-[0.07em] text-fg-tertiary">
            {row.environment.type}
          </span>
        </:col>
        <:col :let={row} label="Runs">
          <span id={"#{@id}-#{row.environment.name}-runs"}>
            <%= if row.deployment do %>
              <span class="font-mono text-xs" title={row.deployment.image}>
                {short_image(row.deployment.image)}
              </span>
            <% else %>
              <span class="text-fg-tertiary">Nothing deployed</span>
            <% end %>
          </span>
        </:col>
        <:col :let={row} label="State">
          <.badge :if={row.deployment}>{row.deployment.state}</.badge>
        </:col>
        <:col :let={row} label="Expires">
          <span :if={row.environment.expires_at} class="eh-record whitespace-nowrap">
            {at(row.environment.expires_at)}
          </span>
          <span :if={is_nil(row.environment.expires_at)} class="text-fg-tertiary">—</span>
        </:col>
      </.table>
    </.table_card>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :history, :map, required: true
  attr :streams, :map, required: true
  attr :deploy?, :boolean, required: true
  attr :graph?, :boolean, default: false

  attr :waiting, :map,
    default: nil,
    doc: "why it waits for its data on a database outside the installation (D-170), or nil"

  attr :undescribed, :string,
    default: nil,
    doc: "why EHOS wrote no description of its business for the domain feed (D-EI), or nil"

  attr :ei_export, :map,
    required: true,
    doc: "what the deployment in force lets out (`Ehos.EiExport.shown/1`)"

  @doc """
  The deployment in force in the environment, with its image, manifest, state and address, and
  "Deploy" for whoever may deploy there; then the deployments and refusals before it, from the
  stream `past`, each with what came next.
  """
  @spec deployments(map()) :: Phoenix.LiveView.Rendered.t()
  def deployments(assigns) do
    ~H"""
    <div id="deployments" class="space-y-6">
      <.section
        id="in-force"
        title={"Current deployment in #{@environment.name}"}
        explained="in-force-explained"
      >
        <:description>
          This section shows the current deployment of {@application.name} in {@environment.name}, and its state. The current deployment runs there, or EHOS starts it.
          <%= if @environment.type == :production do %>
            <%!-- D-105: production is reached only by promoting a candidate. --%>
            In production, only a promotion deploys a new image. First, a person deploys the image
            to an ephemeral environment. Then a person approves the promotion on the
            application's tab Promotions. The promotion also makes the roles of the
            candidate the current roles.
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
          <%!-- D-170: why it waits for its data on a database outside the installation. --%>
          <:item :if={@waiting} title="Waits for">
            <span id="in-force-waiting" class="block">{waiting(@waiting.reason)}</span>
            <span id="in-force-waiting-message" class="block text-xs text-fg-secondary">
              {@waiting.message}
            </span>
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
          <%!-- D-EI: a recipient of the role `ei` reads no item of this deployment. --%>
          <:item :if={@undescribed} title="Business description">
            <span id="in-force-undescribed" data-reason={@undescribed} class="block">
              EHOS could not write it. {undescribed(@undescribed)}
            </span>
            <span class="block text-xs text-fg-secondary">
              A recipient of the role <code>ei</code> reads no description of this deployment. EHOS
              tries again with the next deployment.
            </span>
          </:item>
          <%!-- D-EI: its team reads here that nothing of it leaves, and why. --%>
          <:item :if={@ei_export.state == "paused"} title="Export document">
            <span id="in-force-export-paused" class="block">
              EHOS refused the export document of this deployment. {export_paused(
                @environment,
                @application
              )}
            </span>
            <span class="block text-xs text-fg-secondary">
              {to_export(@environment)} The reasons:
            </span>
            <span
              :for={reason <- @ei_export.reasons}
              class="in-force-export-reason block font-mono text-xs break-words"
            >
              {reason}
            </span>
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

      <.table_card id="before" title="Before" count={@history.before_count}>
        <:description>
          This list shows the other deployments of {@application.name} to {@environment.name},
          newest first. It also shows the deployments that EHOS refused before they ran. The list
          keeps the latest {Deployments.history_limit()} deployments and the latest {Deployments.history_limit()} refusals. Each row shows the state of the deployment, for
          example superseded, failed or refused. Each row names the next deployment and what it
          changed: the image, the manifest or the versions of secrets. A new value of a secret
          makes a new deployment with new versions of secrets. In production, a row also links the
          promotion that brought the deployment.
        </:description>
        <:empty>
          <span id="no-past-deployments">
            No other deployments. A deployment shows here when a later deployment replaces it,
            when it fails, or when EHOS refuses it.
          </span>
        </:empty>

        <%!-- Each row says in two short lines what was deployed; where it came from opens under
        the row, as a version's does on the Promotions tab. --%>
        <.table id="past-deployments" rows={@streams.past}>
          <:col :let={{_id, past}} label="When">
            <span class="eh-record whitespace-nowrap">{at(past.at)}</span>
          </:col>
          <:col :let={{id, past}} label="Version">
            <.past_version id={id} past={past} />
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
          <:detail :let={{id, past}}>
            <.past_details :if={past.kind != :refused} id={id} past={past} />
          </:detail>
        </.table>
      </.table_card>
    </div>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :requests, :list, required: true
  attr :deploy?, :boolean, required: true

  @doc """
  The other applications whose pages ask for credentials for this one there, and those agreed to,
  with "Agree" and "Withdraw" for whoever may deploy there.
  """
  @spec sign_in_requests(map()) :: Phoenix.LiveView.Rendered.t()
  # D-70: an agreement is given only to a workload that asks, and listed until it is withdrawn.
  def sign_in_requests(assigns) do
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
  attr :request, :map, required: true

  @doc "Whether the application asks to read the company's people there, and the agreement's state."
  @spec people_reading(map()) :: Phoenix.LiveView.Rendered.t()
  # D-81: the request and its state; a people manager agrees on the people page, not here.
  def people_reading(assigns) do
    ~H"""
    <.section id="people-reading" title="People" explained="people-reading-why">
      <:description>
        <%= if @request.asks do %>
          {@application.name} asks to {PeopleParts.said(@request.asked)}, in {@environment.name}. It reads the people only as far as a person who manages people agrees on the People page, and only while its deployment here asks.
        <% else %>
          {@application.name} reads none of the company's people in {@environment.name}, because no pending, activating or active deployment here asks for them. The agreement stays for a later deployment that asks. A person who manages people can withdraw it on the People page.
        <% end %>
      </:description>
      <p id="people-reading-state" class="text-sm">
        <%= cond do %>
          <% @request.agreement && @request.asks -> %>
            <.badge kind={:accent}>agreed</.badge>
          <% @request.agreement -> %>
            <.badge kind={:neutral}>agreed, not in use</.badge>
          <% true -> %>
            <.badge kind={:neutral}>asks, not agreed</.badge>
        <% end %>
        <span :if={@request.agreement} id="people-reading-agreed">
          It may {PeopleParts.said(Parts.of(@request.agreement))}.
        </span>
        <span :if={@request.agreement} class="text-fg-tertiary">
          {at(@request.agreement.inserted_at)}{if @request.by, do: " by #{@request.by}"}
        </span>
      </p>
      <p :if={@request.from_template} id="people-reading-from-template" class="text-sm">
        This people agreement came from the environment template {@request.from_template}. While a deployment by a pipeline is pending, activating or active in {@environment.name}, or one failed after the active deployment, {@application.name} cannot read the people through it.
      </p>
    </.section>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :request, :map, required: true

  @doc "Whether the application asks to send mail there, and the mail agreement's state."
  @spec mail_sending(map()) :: Phoenix.LiveView.Rendered.t()
  # D-140: the request and its state; someone who holds ehos.mail.manage agrees on the Installation
  # page, not here.
  def mail_sending(assigns) do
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

  # #802: a deployment another took the place of was replaced by it; one that failed, or was
  # withdrawn, was only followed.
  defp followed(%{deployment: %{state: :superseded}}), do: "Replaced by"
  defp followed(_past), do: "Followed by"

  defp next_anchor(%{id: id}, %{deployment: %{id: id}}), do: "deployments"
  defp next_anchor(%{id: id}, _in_force), do: "deployment-#{id}"

  defp next_name(%{id: id}, %{deployment: %{id: id}}), do: "the current deployment"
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

  attr :id, :string, required: true
  attr :past, :map, required: true

  # What a past deployment ran, in two short lines: its build's title and line, or its image; and
  # the control that opens where it came from. A refusal ran nothing and opens nothing.
  defp past_version(
         %{past: %{kind: :deployment, deployment: %{build: %{id: _} = build}}} = assigns
       ) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <.build_summary id={"#{@id}-build"} build={@build} />
    <span class="block font-mono text-xs text-fg-tertiary" title={@past.deployment.image}>
      {short_image(@past.deployment.image)}
    </span>
    <.detail_toggle for={@id}><span class="text-xs">Details</span></.detail_toggle>
    """
  end

  defp past_version(%{past: %{kind: :deployment}} = assigns) do
    ~H"""
    <span class="block font-mono text-xs" title={@past.deployment.image}>
      {short_image(@past.deployment.image)}
    </span>
    <span class="block text-xs text-fg-tertiary">Deployed by hand, with no build</span>
    <.detail_toggle :if={origin?(@past.deployment)} for={@id}>
      <span class="text-xs">Details</span>
    </.detail_toggle>
    """
  end

  defp past_version(assigns) do
    ~H"""
    <span class="font-mono text-xs" title={@past.image}>{short_image(@past.image)}</span>
    """
  end

  attr :id, :string, required: true
  attr :past, :map, required: true

  # Where a past deployment came from, in full, and its image's whole reference.
  defp past_details(%{past: %{deployment: %{build: %{id: _} = build}}} = assigns) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <.build_details id={"#{@id}-source"} build={@build}>
      <.details_column heading="Image">
        <dt class="text-fg-tertiary">Reference</dt>
        <dd class="font-mono text-xs break-all">{@past.deployment.image}</dd>
      </.details_column>
    </.build_details>
    """
  end

  defp past_details(assigns) do
    ~H"""
    <.origin id={"#{@id}-source"} deployment={@past.deployment} by={@past.by} />
    <span class="mt-2 block font-mono text-xs break-all text-fg-secondary">
      {@past.deployment.image}
    </span>
    """
  end

  @doc "The DOM id of a deployment or a refusal in the list of those before the one in force."
  @spec past_id(map()) :: String.t()
  def past_id(%{kind: :deployment, deployment: deployment}), do: "deployment-#{deployment.id}"
  def past_id(%{kind: :refused, id: id}), do: "refusal-#{id}"

  # An application or an environment, or only its name, as an API caller gave it.
  @typep named :: %{required(:name) => String.t(), optional(atom()) => term()}

  @doc "What the tab says of a sign-in agreement given (`\"agree\"`) or withdrawn (D-70)."
  @spec agreed(String.t(), String.t(), named(), named()) :: String.t()
  def agreed("agree", client, application, environment),
    do:
      "You agreed. The pages of #{client} can get credentials for #{application.name} in " <>
        "#{environment.name}."

  def agreed("withdraw", client, application, environment),
    do:
      "You withdrew the agreement. The pages of #{client} get no new credentials for " <>
        "#{application.name} in #{environment.name}. A credential that EHOS already issued " <>
        "expires within 10 minutes."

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

  # #1079: the versions of the format the deployment the landscape draws from sent, none read.
  defp unread_versions({:unread, [version]}), do: "version #{version}"
  defp unread_versions({:unread, versions}), do: "versions #{Enum.join(versions, ", ")}"

  # D-EI: only a production environment exports, so elsewhere it says what a promotion would do.
  defp export_paused(%{type: :production, name: environment}, application),
    do:
      "So no recipient outside the installation reads a view or the business description of " <>
        "#{application.name} from #{environment}."

  defp export_paused(_environment, application),
    do:
      "If you promote it to a production environment, no recipient outside the installation " <>
        "reads a view or the business description of #{application.name} from there."

  # D-105: production is reached only by promoting a candidate.
  defp to_export(%{type: :production}),
    do: "To export, promote a version with a correct export document."

  defp to_export(_environment),
    do: "Before you promote, deploy a version with a correct export document."

  # D-EI: why EHOS wrote no description of a deployment's business, by the domain feed's reason.
  defp undescribed("timeout"), do: "The description took too long to write."
  defp undescribed("memory"), do: "The description needed more memory than EHOS gives it."

  defp undescribed("too_large"),
    do: "The description is larger than a recipient can read in one answer."

  defp undescribed(_error), do: "An error stopped the work, 3 times."

  @doc """
  What a deployment waits for on a database outside the installation, in words, by the reason the
  operator gives (D-170). The operator's own message says what to do; `docs/refusals.md` lists
  each.
  """
  @spec waiting(String.t()) :: String.t()
  def waiting("ResourceNotChecked"), do: "The check of its database, which has not run yet"
  def waiting("ResourceNotFit"), do: "Its database, which does not pass its check"
  def waiting("DatabaseUnreachable"), do: "Its database, which does not answer"
  def waiting("CertificateNotVerified"), do: "Its database, whose certificate does not verify"
  def waiting("ManagingRoleRefused"), do: "Its database, which refuses EHOS's managing role"
  def waiting("RoleTaken"), do: "A role of its schema, which another binding holds"
  def waiting("SchemaTaken"), do: "Its schema, which another role owns"
  def waiting("SchemaLeft"), do: "Its schema, which is there without its roles"
  def waiting("DataGone"), do: "Its data, which an earlier deployment had and which is gone"
  def waiting("ProvisioningFailed"), do: "Its schema and roles, which EHOS could not make"

  def waiting("ProvisioningUnschedulable"),
    do: "The Job that makes its schema, which cannot start"

  def waiting("ProvisioningNotStarted"), do: "The Job that makes its schema, which cannot start"
  def waiting("Provisioning"), do: "The Job that makes its schema and roles"
  def waiting("RoleNotApplied"), do: "Its roles, which the operator is making"
  def waiting("PasswordNotWritten"), do: "The passwords of its roles"
  def waiting("Granting"), do: "The grants on its schema"
  def waiting("GrantsNotStarted"), do: "The Job that grants on its schema, which cannot start"
  def waiting("GrantsFailed"), do: "The grants on its schema, which failed"
  def waiting("EnvironmentNotReady"), do: "Its environment, which is not ready yet"
  def waiting(_reason), do: "What the operator says below"
end

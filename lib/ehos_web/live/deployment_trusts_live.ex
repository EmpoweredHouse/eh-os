defmodule EhosWeb.DeploymentTrustsLive do
  @moduledoc """
  Lists, sets and removes an application's trusts of GitHub repositories (D-110), at
  `/applications/:name/deployment-trusts`: which repositories' GitHub Actions may deploy its
  candidates to its ephemeral environments, on behalf of the person whose GitHub account started
  the run, and for which refs. Without a GitHub App, the page warns that no one can link
  the account that starts a run (D-222).

  The page opens to whoever holds `ehos.role_binding.manage` or `ehos.application.deploy` within
  the application; the list is for holders of either at the application itself, and setting and
  removing a trust for holders of both, as `Ehos.DeploymentIdentities` checks and records each, as
  the API does. The form, at `?new` in the list's place, warns, before a trust is set, when it
  accepts pull requests or tags, and when it accepts pull requests beside an unprotected branch or
  tag (D-121).
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.role_binding.manage", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.DeploymentIdentities.GitHubAccounts
  alias Ehos.Principals

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]} />
      <p id="trusts-explained-page" class="-mt-3 text-sm text-fg-secondary">
        A run of GitHub Actions in a trusted repository can deploy candidates of {@application.name} to its ephemeral environments. The run needs no stored secret. It deploys on behalf of the
        person whose GitHub account started it. A run cannot deploy to production or approve a
        promotion.
        <.docs_link path="architecture/operation/deployment-identity.md">
          A deployment's own identity
        </.docs_link>
      </p>
      <.object_tabs tabs={@object.tabs} active="settings" />

      <p :if={not @app?} id="no-github-app" class="text-sm">
        This installation has no GitHub App, so no person can link a GitHub account. EHOS refuses
        a run when the GitHub account that started it is linked to no person. Ask the
        installation administrator to run ehosctl upgrade --github-app.
      </p>

      <p :if={not @listable?} id="trusts-unseen" class="text-sm">
        You cannot see the trusted repositories of {@application.name}. You need
        ehos.application.deploy or ehos.role_binding.manage on the whole application. Ask a
        person who manages role bindings for a role that grants one of them.
      </p>

      <.table_card
        :if={@listable?}
        id="trusts"
        title="Trusted repositories"
        count={@trusts_count}
      >
        <:description>
          Runs of GitHub Actions in these repositories can deploy candidates of {@application.name}. Each row shows the refs, GitHub environments and workflow that EHOS
          accepts a run from. It also shows when a person trusted the repository, and who.
        </:description>
        <:actions :if={@manage? and not @trusting?}>
          <.button
            variant="primary"
            id="new-trust-button"
            patch={~p"/applications/#{@application.name}/deployment-trusts?new"}
          >
            Trust a repository
          </.button>
        </:actions>
        <:form :if={@trusting?}>
          <.new_trust application={@application} form={@form} warnings={@warnings} />
        </:form>
        <:empty>
          <span id="no-trusts">
            No trusted repositories. A repository shows here when a person selects
            <strong>Trust a repository</strong>
            and adds it.
          </span>
        </:empty>
        <.table id="trusts-list" rows={@streams.trusts}>
          <:col :let={{_id, trust}} label="Repository">
            <span class="font-mono">{trust.repository}</span>
            <span class="text-fg-tertiary">({trust.repository_id})</span>
          </:col>
          <:col :let={{_id, trust}} label="Accepts">
            <span :for={ref <- trust.refs} class="block font-mono text-xs">{ref}</span>
            <span :for={environment <- trust.environments} class="block text-xs">
              in GitHub environment <span class="font-mono">{environment}</span>
            </span>
            <span :if={trust.ref_protected} class="block text-xs">protected refs only</span>
            <span :if={trust.workflow} class="block font-mono text-xs">{trust.workflow}</span>
            <span
              :for={warning <- DeploymentIdentity.warnings(trust)}
              id={"trust-#{trust.id}-warning-#{warning}"}
              class="block text-xs text-fg-tertiary"
            >
              {warned(warning)}
            </span>
          </:col>
          <:col :let={{_id, trust}} label="Set">
            {at(trust.inserted_at)}{if by = @labels[trust.created_by_id], do: " by #{by}"}
          </:col>
          <%!-- #1211: a row's action, which keeps its label on one line at the end of the row. --%>
          <:action :let={{_id, trust}} :if={@manage?}>
            <.button
              id={"untrust-#{trust.id}"}
              variant="danger"
              class="whitespace-nowrap"
              phx-click="untrust"
              phx-value-id={trust.id}
              data-confirm={"Stop trusting #{trust.repository}? EHOS refuses its runs and their credentials at once. To undo this, trust the repository again."}
            >
              Stop trusting
            </.button>
          </:action>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  attr :application, :map, required: true
  attr :form, :any, required: true
  attr :warnings, :list, required: true

  # The form that adds a trusted repository, under the head of the card.
  defp new_trust(assigns) do
    ~H"""
    <section id="new-trust" class="space-y-3">
      <h3 class="text-sm font-medium text-fg">Trust a repository</h3>
      <p class="text-sm">
        EHOS identifies a repository by its GitHub IDs, not by its name. A new repository with
        the same name gets new IDs. This command shows the IDs:
        <code class="font-mono text-xs">gh api repos/OWNER/NAME --jq '.owner.id, .id'</code>
      </p>
      <p class="text-sm">
        If you give GitHub environments or a workflow, EHOS accepts only a run that uses them.
      </p>

      <.form
        for={@form}
        id="trust-form"
        phx-change="validate"
        phx-submit="trust"
        class="space-y-3"
      >
        <.input
          field={@form[:repository]}
          type="text"
          label="Repository, as owner/name"
          placeholder="acme/billing"
        />
        <div class="flex flex-wrap gap-3">
          <.input field={@form[:repository_owner_id]} type="text" label="Owner ID" />
          <.input field={@form[:repository_id]} type="text" label="Repository ID" />
        </div>
        <.input
          field={@form[:refs]}
          type="textarea"
          label="Accepted refs, one per line"
          placeholder="refs/heads/main"
        />
        <.input
          field={@form[:environments]}
          type="textarea"
          label="GitHub environments, one per line (optional)"
        />
        <.input field={@form[:ref_protected]} type="checkbox" label="Accept protected refs only" />
        <.input
          field={@form[:workflow]}
          type="text"
          label="Workflow (optional)"
          placeholder=".github/workflows/preview.yml"
        />

        <.notice :if={:pull_requests in @warnings} id="warning-pull-requests">
          Keep the setting "Send write tokens to workflows from fork pull requests" off in the
          repository. This trust accepts pull requests. If the setting is on, a pull request from
          a fork gets a token. That token does not show that the pull request comes from a fork.
        </.notice>
        <.notice :if={:tags in @warnings} id="warning-tags">
          This trust accepts tags from any ref. Any person with write access to the repository can
          push a tag that no ruleset protects. To limit this, select <strong>Accept protected refs only</strong>.
        </.notice>
        <.notice :if={:branches in @warnings} id="warning-branches">
          This trust accepts pull requests, and also branches or tags from any ref. The run of a
          pull request reaches only the ephemeral environment of that pull request. The run of a
          branch or a tag reaches each ephemeral environment of the application. Any person who
          can push an accepted branch or tag can run code there. To limit this, select <strong>Accept protected refs only</strong>.
        </.notice>

        <div class="flex items-center gap-3">
          <.button id="trust" type="submit" variant="primary">Trust repository</.button>
          <.link
            id="back-to-trusts"
            patch={~p"/applications/#{@application.name}/deployment-trusts"}
            class="text-sm underline"
          >
            Cancel
          </.link>
        </div>
      </.form>
    </section>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:trusting?, false)
     |> assign(:app?, GitHubAccounts.app?())
     |> stream_configure(:trusts, dom_id: &"trust-#{&1.id}")}
  end

  # `?new` opens a blank form under the head of the list, for someone who may set a trust, read
  # when the form is opened rather than when the list was last shown (#708). The list is read
  # each time the address changes.
  @impl true
  def handle_params(params, _uri, socket) do
    new? = Map.has_key?(params, "new")
    socket = if new?, do: manageable(socket), else: socket
    trusting? = new? and socket.assigns.manage?
    title = if trusting?, do: "Trust a repository", else: "Trusted repositories"
    socket = assign(socket, trusting?: trusting?, page_title: title)

    cond do
      trusting? ->
        {:noreply, socket |> load() |> assign(:form, blank_form()) |> assign(:warnings, [])}

      # #688: the form's address, for someone who may not set a trust, is the list's.
      new? ->
        {:noreply,
         push_patch(socket,
           to: ~p"/applications/#{socket.assigns.application.name}/deployment-trusts"
         )}

      true ->
        {:noreply, load(socket)}
    end
  end

  @impl true
  def handle_event("validate", %{"trust" => params}, socket) do
    changeset = changeset(params)

    {:noreply,
     socket
     |> assign(:form, to_form(%{changeset | params: params}, as: :trust, action: :validate))
     |> assign(:warnings, DeploymentIdentity.warnings(changeset))}
  end

  def handle_event("trust", %{"trust" => params}, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case DeploymentIdentities.trust(scope, application.name, attrs(params)) do
      {:ok, trust} ->
        {:noreply,
         socket
         |> put_flash(:info, "You trusted the repository #{trust.repository}.")
         |> push_patch(to: ~p"/applications/#{application.name}/deployment-trusts")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(%{changeset | params: params}, as: :trust, action: :insert))
         |> assign(:warnings, DeploymentIdentity.warnings(changeset))}

      # #699: the right to set a trust is gone, so the form is too; the list says what is left.
      {:error, :forbidden} ->
        {:noreply,
         socket
         |> put_flash(:error, said(:forbidden, :trust))
         |> push_patch(to: ~p"/applications/#{application.name}/deployment-trusts")}

      # The form stays, for the reason to be read beside it; the list is read when it is shown.
      {:error, reason} ->
        {:noreply, put_flash(socket, :error, said(reason, :trust))}
    end
  end

  def handle_event("untrust", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns

    case DeploymentIdentities.untrust(scope, application.name, params["id"]) do
      {:ok, trust} ->
        {:noreply,
         socket
         |> put_flash(:info, "You stopped trusting the repository #{trust.repository}.")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, said(reason, :untrust)) |> load()}
    end
  end

  # EhosWeb.Authorize let in whoever holds either capability anywhere within the application; the
  # list is read only for those who may see it, so a page open to the others records nothing.
  defp load(socket) do
    %{current_scope: scope, application: application} = socket.assigns
    listable? = DeploymentIdentities.listable?(scope, application)

    trusts =
      with true <- listable?,
           {:ok, trusts} <- DeploymentIdentities.list(scope, application.name) do
        trusts
      else
        _refused -> []
      end

    labels =
      trusts
      |> Enum.map(& &1.created_by_id)
      |> Principals.labels()
      |> Map.new(fn {id, %{label: label}} -> {id, label} end)

    socket
    |> assign(:listable?, listable?)
    |> assign(:trusts_count, length(trusts))
    |> assign(:labels, labels)
    |> manageable()
    |> stream(:trusts, trusts, reset: true)
  end

  defp manageable(%{assigns: %{current_scope: scope, application: application}} = socket),
    do: assign(socket, :manage?, DeploymentIdentities.manageable?(scope, application))

  # The same changeset the form validates and the decision refuses with, before anything is typed.
  defp blank_form,
    do: to_form(Ecto.Changeset.change(%DeploymentIdentity{}), as: :trust)

  defp changeset(params),
    do: DeploymentIdentity.create_changeset(%DeploymentIdentity{}, attrs(params))

  # The form's lines as lists, and its checkbox as a boolean, as the API takes them.
  defp attrs(params) do
    params
    |> Map.take(~w(repository repository_owner_id repository_id workflow))
    |> Map.put("refs", lines(params["refs"]))
    |> Map.put("environments", lines(params["environments"]))
    |> Map.put("ref_protected", params["ref_protected"] == "true")
  end

  defp lines(text) when is_binary(text), do: String.split(text, ["\r\n", "\n"], trim: true)
  defp lines(_text), do: []

  defp said(:forbidden, _action),
    do:
      "You cannot trust a repository or stop trusting one here. You need " <>
        "ehos.application.deploy and ehos.role_binding.manage on the application. " <>
        "Ask a person who manages role bindings for roles that grant them."

  defp said(:too_many_trusts, _action),
    do:
      "You cannot trust another repository. The application has the most trusted " <>
        "repositories that EHOS allows. Stop trusting a repository first."

  defp said(:not_found, :untrust),
    do: "EHOS does not trust this repository now. Reload the page."

  defp said(:not_found, :trust), do: "EHOS does not find this application. Reload the page."

  defp warned(:pull_requests),
    do: "Keep \"Send write tokens to workflows from fork pull requests\" off in the repository."

  defp warned(:tags), do: "EHOS accepts a tag from any person with write access."

  defp warned(:branches),
    do:
      "A branch or a tag from any person with write access reaches each ephemeral environment " <>
        "of the application."

  defp at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end

defmodule EhosWeb.DeploymentTrustsLive do
  @moduledoc """
  An application's trusts of GitHub repositories (D-110), at
  `/applications/:name/deployment-trusts`: which repositories' GitHub Actions may deploy its
  candidates to its ephemeral environments, on behalf of the person whose GitHub account started
  the run, and for which refs.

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

  alias Ehos.Accounts
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header :if={not @trusting?}>
        {@application.name}'s deployments from CI
        <:subtitle>
          GitHub Actions in a trusted repository may deploy {@application.name}'s candidates to its
          ephemeral environments, with no stored secret, on behalf of the person whose GitHub
          account started the run. Never to production, never an approval.
          <.docs_link path="architecture/operation/deployment-identity.md">
            A deployment's own identity
          </.docs_link>
          <.link navigate={~p"/applications/#{@application.name}"} class="underline">
            Back to {@application.name}
          </.link>
        </:subtitle>
        <:actions>
          <.button
            :if={@manage?}
            variant="primary"
            id="new-trust-button"
            patch={~p"/applications/#{@application.name}/deployment-trusts?new"}
          >
            Trust a repository
          </.button>
        </:actions>
      </.header>

      <.header :if={@trusting?}>
        Trust a repository
        <:subtitle>
          Its GitHub Actions may deploy {@application.name}'s candidates to its ephemeral
          environments.
          <.link
            id="back-to-trusts"
            patch={~p"/applications/#{@application.name}/deployment-trusts"}
            class="underline"
          >
            Back to the trusted repositories
          </.link>
        </:subtitle>
      </.header>

      <p :if={not @trusting? and not @listable?} id="trusts-unseen" class="text-sm">
        Seeing {@application.name}'s trusts needs ehos.role_binding.manage or
        ehos.application.deploy on the whole application.
      </p>

      <.section :if={not @trusting? and @listable?} id="trusts" title="Trusted repositories">
        <:description>
          The repositories whose GitHub Actions runs may deploy {@application.name}'s candidates,
          each with the refs, GitHub environments and workflow it accepts a run from, and when it
          was set.
        </:description>
        <p :if={@trusts_count == 0} id="no-trusts" class="text-sm text-fg-tertiary">
          No repository is trusted: {@application.name} is deployed only by people.
        </p>
        <.table :if={@trusts_count > 0} id="trusts-list" rows={@streams.trusts}>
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
          <:col :let={{_id, trust}} :if={@manage?} label="">
            <.button
              id={"untrust-#{trust.id}"}
              variant="danger"
              phx-click="untrust"
              phx-value-id={trust.id}
              data-confirm={"Stop trusting #{trust.repository}? Its credentials stop working at once."}
            >
              Remove
            </.button>
          </:col>
        </.table>
      </.section>

      <section :if={@trusting?} id="new-trust" class="space-y-3">
        <p class="text-sm">
          EHOS names a repository by GitHub's ids, which a rename or a repository made again under
          the same name does not keep.
          <code class="font-mono text-xs">gh api repos/OWNER/NAME --jq '.owner.id, .id'</code>
          prints them.
        </p>

        <.form
          for={@form}
          id="trust-form"
          phx-change="validate"
          phx-submit="trust"
          class="space-y-3"
        >
          <.input field={@form[:repository]} type="text" label="Repository (owner/name)" />
          <div class="flex flex-wrap gap-3">
            <.input field={@form[:repository_owner_id]} type="text" label="Owner's id" />
            <.input field={@form[:repository_id]} type="text" label="Repository's id" />
          </div>
          <.input
            field={@form[:refs]}
            type="textarea"
            label="Refs it accepts, one a line (refs/pull/*/merge, refs/heads/main)"
          />
          <.input
            field={@form[:environments]}
            type="textarea"
            label="Only in these GitHub environments, one a line (optional)"
          />
          <.input field={@form[:ref_protected]} type="checkbox" label="Only protected refs" />
          <.input
            field={@form[:workflow]}
            type="text"
            label="Only this workflow, such as .github/workflows/preview.yml (optional)"
          />

          <.notice :if={:pull_requests in @warnings} id="warning-pull-requests">
            It accepts pull requests. Keep the repository's "Send write tokens to workflows from
            fork pull requests" off: with it on, a fork's pull request gets a token, and its claims
            do not say it is a fork's.
          </.notice>
          <.notice :if={:tags in @warnings} id="warning-tags">
            It accepts tags without requiring a protected ref: anyone who can write to the
            repository can push a tag that no ruleset protects.
          </.notice>
          <.notice :if={:branches in @warnings} id="warning-branches">
            It accepts pull requests, and branches or tags without requiring a protected ref. A
            pull request's run reaches its own preview alone, but a branch's or a tag's reaches
            every preview of the application, and anyone who can push one it accepts can run
            there.
          </.notice>

          <.button id="trust" type="submit" variant="primary">Trust</.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:trusting?, false)
     |> stream_configure(:trusts, dom_id: &"trust-#{&1.id}")}
  end

  # `?new` opens a blank form in place of the list, for someone who may set a trust, read when the
  # form is opened rather than when the list was last shown (#708). The list is read whenever it is
  # shown: what was streamed to it while the form stood in its place is gone.
  @impl true
  def handle_params(params, _uri, socket) do
    new? = Map.has_key?(params, "new")
    socket = if new?, do: manageable(socket), else: socket
    trusting? = new? and socket.assigns.manage?
    title = if trusting?, do: "Trust a repository", else: "Deployments from CI"
    socket = assign(socket, trusting?: trusting?, page_title: title)

    cond do
      trusting? ->
        {:noreply, socket |> assign(:form, blank_form()) |> assign(:warnings, [])}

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
         |> put_flash(:info, "#{trust.repository} is trusted.")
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
         socket |> put_flash(:info, "#{trust.repository} is no longer trusted.") |> load()}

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
      |> Accounts.principal_labels()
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

  defp blank_form, do: to_form(%{}, as: :trust)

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
    do: "Setting and removing trusts needs ehos.role_binding.manage and ehos.application.deploy."

  defp said(:too_many_trusts, _action),
    do: "The application has as many trusts in force as it may have; remove one first."

  defp said(:not_found, :untrust), do: "That trust is no longer in force."
  defp said(:not_found, :trust), do: "The application is no longer there."

  defp warned(:pull_requests),
    do: "Keep \"Send write tokens to workflows from fork pull requests\" off in the repository."

  defp warned(:tags), do: "Any tag anyone with write access pushes is accepted."

  defp warned(:branches),
    do:
      "A branch or tag anyone with write access pushes reaches every preview, not one pull " <>
        "request's."

  defp at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end

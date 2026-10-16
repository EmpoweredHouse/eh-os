defmodule EhosWeb.GitHubAccountsLive do
  @moduledoc """
  GitHub accounts linked to people (D-110), at `/github-accounts`: the runs an account starts in a
  trusted repository are attributed to its person, and four eyes keeps them from approving what
  those runs put on trial.

  It needs no capability: a person sees their own accounts and claims one from a run of theirs
  that EHOS refused because no person was linked to it, where GitHub signed the account's id and
  login. A people manager (`ehos.people.manage`) also sees the claims waiting, and confirms or
  refuses each; nobody confirms their own. Each action goes through
  `Ehos.DeploymentIdentities.GitHubAccounts`, which checks and records it, as the API does.
  """

  use EhosWeb, :live_view

  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.GitHubAccounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        GitHub accounts
        <:subtitle>
          A run of GitHub Actions in a trusted repository deploys a candidate on behalf of the
          person its GitHub account is linked to, who may then not approve its promotion. Linking
          takes you and a people manager.
        </:subtitle>
      </.header>

      <section id="my-github-accounts" class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Yours</h2>
        <.table id="mine" rows={@streams.mine}>
          <:col :let={{_id, account}} label="Account">
            <span class="font-mono">{account.login}</span>
            <span class="text-fg-tertiary">({account.github_id})</span>
          </:col>
          <:col :let={{_id, account}} label="State">
            <.badge :if={account.confirmed_at} kind={:accent}>linked</.badge>
            <.badge :if={is_nil(account.confirmed_at)} kind={:neutral}>
              waiting for a people manager
            </.badge>
          </:col>
          <:col :let={{_id, account}} label="">
            <.button
              id={"remove-#{account.id}"}
              phx-click="remove"
              phx-value-id={account.id}
              data-confirm={"Remove #{account.login}? Its runs are then attributed to nobody."}
            >
              Remove
            </.button>
          </:col>
          <:empty>
            <span id="no-accounts">No GitHub account is linked to you.</span>
          </:empty>
        </.table>
      </section>

      <section id="claimable" class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Runs to claim from</h2>
        <p class="text-sm">
          Runs of the last week that EHOS refused because their GitHub account is linked to nobody,
          in the applications you may deploy. Claim the one that is yours.
        </p>
        <.table id="claimable-runs" rows={@streams.claimable}>
          <:col :let={{_id, run}} label="Account">
            <span class="font-mono">{run.login}</span>
            <span class="text-fg-tertiary">({run.github_id})</span>
          </:col>
          <:col :let={{_id, run}} label="Run">
            <span class="font-mono text-xs">{run.repository} {run.ref}</span>
          </:col>
          <:col :let={{_id, run}} label="When">{at(run.at)}</:col>
          <:col :let={{_id, run}} label="">
            <.button
              id={"claim-#{run.exchange}"}
              phx-click="claim"
              phx-value-exchange={run.exchange}
              data-confirm={"Is #{run.login} your GitHub account?"}
            >
              It is mine
            </.button>
          </:col>
          <:empty>
            <span id="no-claimable">No refused run to claim from.</span>
          </:empty>
        </.table>
      </section>

      <section :if={@manager?} id="waiting" class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Waiting for you</h2>
        <.table id="waiting-claims" rows={@streams.waiting}>
          <:col :let={{_id, account}} label="Person">{account.person.email}</:col>
          <:col :let={{_id, account}} label="Claims">
            <span class="font-mono">{account.login}</span>
            <span class="text-fg-tertiary">({account.github_id})</span>
          </:col>
          <:col :let={{_id, account}} label="">
            <.button
              :if={account.person_id != @current_scope.person.id}
              id={"confirm-#{account.id}"}
              phx-click="confirm"
              phx-value-id={account.id}
              phx-value-github_id={account.github_id}
              data-confirm={"Is #{account.login} #{account.person.email}'s GitHub account?"}
            >
              Confirm
            </.button>
            <.button
              id={"refuse-#{account.id}"}
              phx-click="remove"
              phx-value-id={account.id}
            >
              Refuse
            </.button>
          </:col>
          <:empty>
            <span id="no-waiting">No claim is waiting.</span>
          </:empty>
        </.table>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> stream_configure(:claimable, dom_id: &"run-#{&1.exchange}")
     |> load()}
  end

  @impl true
  def handle_event("claim", params, socket) do
    case GitHubAccounts.claim(socket.assigns.current_scope, params["exchange"]) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{account.login} is claimed; a people manager confirms it.")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, said(reason)) |> load()}
    end
  end

  def handle_event("confirm", params, socket) do
    case GitHubAccounts.confirm(socket.assigns.current_scope, params["id"], params["github_id"]) do
      {:ok, account} ->
        {:noreply, socket |> put_flash(:info, "#{account.login} is linked.") |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, said(reason)) |> load()}
    end
  end

  def handle_event("remove", params, socket) do
    case GitHubAccounts.remove(socket.assigns.current_scope, params["id"]) do
      {:ok, account} ->
        {:noreply, socket |> put_flash(:info, "#{account.login} is removed.") |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, said(reason)) |> load()}
    end
  end

  defp load(socket) do
    scope = socket.assigns.current_scope
    manager? = Authority.allowed?(scope.person, "ehos.people.manage", :platform)

    waiting =
      case manager? && GitHubAccounts.waiting(scope) do
        {:ok, waiting} -> waiting
        _none -> []
      end

    socket
    |> assign(:manager?, manager?)
    |> stream(:mine, GitHubAccounts.mine(scope), reset: true)
    |> stream(:claimable, GitHubAccounts.claimable(scope), reset: true)
    |> stream(:waiting, waiting, reset: true)
  end

  defp said(:forbidden), do: "That needs ehos.people.manage."
  defp said(:not_found), do: "That GitHub account is no longer there."
  defp said(:not_claimable), do: "That run is no longer one to claim from."
  defp said(:changed), do: "The claim changed since it was shown."
  defp said(:self), do: "Your own GitHub account is confirmed by someone else."
  defp said(:already_linked), do: "That GitHub account is already linked to another person."

  defp at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end

defmodule EhosWeb.GitHubAccountsLive do
  @moduledoc """
  Lists, confirms and removes the GitHub accounts linked to people (D-110), at `/github-accounts`:
  the runs an account starts in a
  trusted repository are attributed to its person, and four eyes keeps them from approving what
  those runs put on trial.

  It needs no capability: a person sees their own accounts and claims one from a run of theirs
  that EHOS refused because no person was linked to it, where GitHub signed the account's id and
  login. A people manager (`ehos.people.manage`) also sees the claims waiting, and confirms or
  refuses each; nobody confirms their own, unless they are the only people manager (D-152). Each
  action goes through `Ehos.DeploymentIdentities.GitHubAccounts`, which checks and records it, as
  the API does.
  """

  use EhosWeb, :live_view

  alias Ehos.DeploymentIdentities.GitHubAccounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        GitHub accounts
        <:subtitle>
          A run of GitHub Actions in a trusted repository deploys a candidate for a person. EHOS
          finds that person from the GitHub account that started the run. If four eyes is on, that
          person cannot approve the promotion of the candidate. You claim your GitHub account here,
          and a people manager confirms the claim. If you are the only people manager, you confirm
          it.
          <.docs_link path="architecture/operation/deployment-identity.md">
            A deployment's own identity
          </.docs_link>
        </:subtitle>
      </.header>

      <.section id="my-github-accounts" title="Yours">
        <:description>
          The GitHub accounts that you claimed. After a people manager confirms an account, its
          runs in a trusted repository deploy on your behalf.
        </:description>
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
              variant="danger"
              phx-click="remove"
              phx-value-id={account.id}
              data-confirm={"Remove the GitHub account #{account.login}? EHOS then refuses its runs. To link it again, claim it from a refused run."}
            >
              Remove GitHub account
            </.button>
          </:col>
          <:empty>
            <span id="no-accounts">
              No GitHub accounts. An account shows here when you claim it from a refused run.
            </span>
          </:empty>
        </.table>
      </.section>

      <.section id="claimable" title="Refused runs">
        <:description>
          EHOS refused these runs because no person is linked to their GitHub account. The list
          shows the runs of the last 7 days in the applications that you can deploy. Claim the one
          that is yours.
        </:description>
        <.table id="claimable-runs" rows={@streams.claimable}>
          <:col :let={{_id, run}} label="Account">
            <span class="font-mono">{run.login}</span>
            <span class="text-fg-tertiary">({run.github_id})</span>
          </:col>
          <:col :let={{_id, run}} label="Run"><.run run={run} /></:col>
          <:col :let={{_id, run}} label="When">{at(run.at)}</:col>
          <:col :let={{_id, run}} label="">
            <.button
              id={"claim-#{run.exchange}"}
              phx-click="claim"
              phx-value-exchange={run.exchange}
              data-confirm={"Claim the GitHub account #{run.login} as yours? Its runs deploy on your behalf after a people manager confirms the claim."}
            >
              Claim GitHub account
            </.button>
          </:col>
          <:empty>
            <span id="no-claimable">
              No refused runs. A run shows here when EHOS refuses it because no person is linked to
              its GitHub account.
            </span>
          </:empty>
        </.table>
      </.section>

      <.section :if={@manager?} id="waiting" title="Claims to confirm">
        <:description>
          People claimed these GitHub accounts. A people manager confirms or refuses each claim.
          Nobody confirms their own claim, unless they are the only people manager. The owner of a
          GitHub account chooses its login, so a login proves nothing. Before you confirm, check
          the run with the person outside EHOS. After you confirm, the runs of that account deploy
          on behalf of that person.
        </:description>
        <.table id="waiting-claims" rows={@streams.waiting}>
          <:col :let={{_id, %{account: account}}} label="Person">{account.person.email}</:col>
          <:col :let={{_id, %{account: account, contested: contested}}} label="GitHub account">
            <span class="font-mono">{account.login}</span>
            <span class="text-fg-tertiary">({account.github_id})</span>
            <.badge :if={contested} id={"contested-#{account.id}"} kind={:error}>
              claimed by another person too
            </.badge>
          </:col>
          <:col :let={{_id, %{run: run}}} label="Run">
            <.run :if={run} run={run} />
          </:col>
          <:col :let={{_id, %{account: account, confirmable: confirmable}}} label="">
            <.button
              :if={confirmable}
              id={"confirm-#{account.id}"}
              phx-click="confirm"
              phx-value-id={account.id}
              phx-value-github_id={account.github_id}
              data-confirm={"Confirm #{account.login} as the GitHub account of #{account.person.email}? Its runs then deploy on behalf of this person. The person or a people manager can remove the account later."}
            >
              Confirm claim
            </.button>
            <.button
              id={"refuse-#{account.id}"}
              variant="danger"
              phx-click="remove"
              phx-value-id={account.id}
              data-confirm={"Refuse the claim of #{account.person.email} to #{account.login}? EHOS removes the claim. The person can claim the account again from a refused run."}
            >
              Refuse claim
            </.button>
          </:col>
          <:empty>
            <span id="no-waiting">
              No claims to confirm. A claim shows here when a person claims a GitHub account from a
              refused run.
            </span>
          </:empty>
        </.table>
      </.section>
    </Layouts.app>
    """
  end

  attr :run, :map, required: true

  # What GitHub signed of the run: where, which ref, what started it, the commit, and its page.
  defp run(assigns) do
    ~H"""
    <span class="block font-mono text-xs">{@run.repository} {@run.ref}</span>
    <span class="block text-xs text-fg-tertiary">
      {@run.event_name} {@run.sha && String.slice(@run.sha, 0, 12)}
    </span>
    <a
      :if={@run.run_url}
      href={@run.run_url}
      target="_blank"
      rel="noopener noreferrer"
      class="text-xs underline"
    >
      the run on GitHub
    </a>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> stream_configure(:claimable, dom_id: &"run-#{&1.exchange}")
     |> stream_configure(:waiting, dom_id: &"waiting-#{&1.account.id}")
     |> load()}
  end

  @impl true
  def handle_event("claim", params, socket) do
    case GitHubAccounts.claim(socket.assigns.current_scope, params["exchange"]) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, claimed(account, socket.assigns.manager?))
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  def handle_event("confirm", params, socket) do
    case GitHubAccounts.confirm(socket.assigns.current_scope, params["id"], params["github_id"]) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "You confirmed the GitHub account #{account.login}.")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  def handle_event("remove", params, socket) do
    case GitHubAccounts.remove(socket.assigns.current_scope, params["id"]) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "You removed the GitHub account #{account.login}.")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  defp load(socket) do
    scope = socket.assigns.current_scope

    {manager?, waiting} =
      case GitHubAccounts.waiting(scope) do
        {:ok, waiting} -> {true, waiting}
        {:error, :forbidden} -> {false, []}
      end

    socket
    |> assign(:manager?, manager?)
    |> stream(:mine, GitHubAccounts.mine(scope), reset: true)
    |> stream(:claimable, GitHubAccounts.claimable(scope), reset: true)
    |> stream(:waiting, waiting, reset: true)
  end

  defp claimed(account, false),
    do: "You claimed the GitHub account #{account.login}. A people manager confirms the claim."

  defp claimed(account, true),
    do:
      "You claimed the GitHub account #{account.login}. A people manager confirms the claim. " <>
        "If you are the only people manager, you confirm it."

  @doc """
  The sentence for a claim refused for `reason`: the page's, and EHOS's API's where it names
  nothing that only the page has (`EhosWeb.GitHubAccountController`).
  """
  @spec refusal(atom()) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot confirm, refuse or remove this claim. " <>
        "Ask a person who manages role bindings for a role that grants ehos.people.manage."

  def refusal(:not_found),
    do: "EHOS does not find this GitHub account. Somebody removed it. Reload the page."

  def refusal(:not_claimable),
    do: "You cannot claim from this run now. Reload the page and choose a run from the list."

  def refusal(:changed),
    do: "The claim changed after this page loaded. Reload the page and try again."

  def refusal(:self),
    do: "You cannot confirm your own claim. Another people manager must confirm it."

  def refusal(:already_linked),
    do: "The GitHub account is already linked to another person. Refuse this claim."

  defp at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end

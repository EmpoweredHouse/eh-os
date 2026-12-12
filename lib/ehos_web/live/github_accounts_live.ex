defmodule EhosWeb.GitHubAccountsLive do
  @moduledoc """
  Lists and removes the GitHub accounts linked to a person (D-110), at `/github-accounts`: the runs
  an account starts in a trusted repository are attributed to its person, and four eyes keeps them
  from approving what those runs put on trial.

  It needs no capability: a person sees their own links and removes one. Under D-222 a person
  links an account by signing in with GitHub, which this page does not offer yet. Each action goes through
  `Ehos.DeploymentIdentities.GitHubAccounts`, which checks and records it, as the API does.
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
          person cannot approve the promotion of the candidate. A GitHub account stays linked to
          you until you or a people manager removes it.
          <.docs_link path="architecture/operation/deployment-identity.md">
            A deployment's own identity
          </.docs_link>
        </:subtitle>
      </.header>

      <.section id="my-github-accounts" title="Yours">
        <:description>
          The GitHub accounts that are linked to you. Their runs in a trusted repository deploy on
          your behalf.
        </:description>
        <.table id="mine" rows={@streams.mine}>
          <:col :let={{_id, account}} label="Account">
            <span class="font-mono">{account.login}</span>
            <span class="text-fg-tertiary">({account.github_id})</span>
          </:col>
          <:col :let={{_id, _account}} label="State">
            <.badge kind={:accent}>linked</.badge>
          </:col>
          <:col :let={{_id, account}} label="">
            <.button
              id={"remove-#{account.id}"}
              variant="danger"
              phx-click="remove"
              phx-value-id={account.id}
              data-confirm={"Remove the GitHub account #{account.login}? EHOS then refuses its runs. You cannot link it again on this page."}
            >
              Remove GitHub account
            </.button>
          </:col>
          <:empty>
            <span id="no-accounts">
              No GitHub accounts. An account shows here when it is linked to you.
            </span>
          </:empty>
        </.table>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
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

  defp load(socket),
    do: stream(socket, :mine, GitHubAccounts.mine(socket.assigns.current_scope), reset: true)

  @doc """
  The sentence for a refusal of `reason`: the page's, and EHOS's API's
  (`EhosWeb.GitHubAccountController`).
  """
  @spec refusal(:forbidden | :not_found) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot remove this GitHub account. A person can remove their own account. " <>
        "For any other, ask a person who manages role bindings for a role that grants " <>
        "ehos.people.manage."

  def refusal(:not_found),
    do: "EHOS does not find this GitHub account. Somebody removed it. Reload the page."
end

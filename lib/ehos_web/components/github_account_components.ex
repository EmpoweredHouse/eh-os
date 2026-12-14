defmodule EhosWeb.GitHubAccountComponents do
  @moduledoc """
  Shows the GitHub accounts linked to a person (D-222): the card of a person's page that a people
  manager sees, at the person's name and sign-in and at their roles, and how each account was
  proved, which a person's own GitHub accounts page says too.
  """

  use EhosWeb, :html

  alias Ehos.Accounts.Scope
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}

  @doc """
  The card "GitHub" of a person's page, `person-github`: the accounts linked to the person, as
  `Ehos.DeploymentIdentities.GitHubAccounts.list/2` gives them to a people manager.

  ## Examples

      <.person_github accounts={@github_accounts} />
  """
  attr :accounts, :list, required: true, doc: "the person's linked GitHub accounts"

  @spec person_github(map()) :: Phoenix.LiveView.Rendered.t()
  def person_github(assigns) do
    ~H"""
    <.table_card id="person-github" title="GitHub" count={length(@accounts)}>
      <:description>
        The GitHub accounts that are linked to this person. A run of GitHub Actions that one of
        them starts in a trusted repository deploys on behalf of this person.
        <.docs_link path="architecture/operation/deployment-identity.md">
          A deployment's own identity
        </.docs_link>
      </:description>
      <:empty>
        No GitHub accounts. An account shows here when this person links it.
      </:empty>
      <.table id="person-github-table" rows={@accounts} row_id={&"person-github-#{&1.id}"}>
        <:col :let={account} label="Account">
          <span class="font-mono">{account.login}</span>
          <span class="text-fg-tertiary">({account.github_id})</span>
        </:col>
        <:col :let={account} label="Linked">
          {Calendar.strftime(account.linked_at, "%Y-%m-%d %H:%M UTC")}
        </:col>
        <:col :let={account} label="Proof">
          <.badge kind={:accent}>{proof(account.proof)}</.badge>
        </:col>
      </.table>
    </.table_card>
    """
  end

  @doc """
  The GitHub accounts linked to the person `person_id`, as the API gives them to a people manager
  (`Ehos.DeploymentIdentities.GitHubAccounts.list/2`), for `person_github/1`; `nil` for anyone
  else, who is not shown the card. Asked on each patch, so a capability taken while the page is
  open hides it.
  """
  @spec person_accounts(Scope.t() | nil, Ecto.UUID.t()) :: [GitHubAccount.t()] | nil
  def person_accounts(scope, person_id) do
    case GitHubAccounts.list(scope, person: person_id) do
      {:ok, accounts} -> accounts
      {:error, :forbidden} -> nil
    end
  end

  @doc "How a linked GitHub account was proved to be its person's, as the console says it."
  @spec proof(:github_sign_in | :run_claim) :: String.t()
  def proof(:github_sign_in), do: "signed in with GitHub"
  def proof(:run_claim), do: "claimed"
end

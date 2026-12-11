defmodule EhosWeb.GitHubAccountController do
  @moduledoc """
  The GitHub accounts linked to people, through EHOS's API (D-110), by the same functions as the
  console's (`Ehos.DeploymentIdentities.GitHubAccounts`):

  - `GET /api/v1/me/github-accounts` lists one's own links, each with when it was made and how it
    was proved (D-222), and no run to claim from;
  - `DELETE /api/v1/me/github-accounts/:id` removes one's own;
  - `GET /api/v1/github-accounts` lists the claims waiting, none since D-222, for a people manager;
  - `DELETE /api/v1/github-accounts/:id` removes one, as a people manager;
  - `POST /api/v1/me/github-accounts` and `POST /api/v1/github-accounts/:id/confirm`, D-110's
    claim and confirmation, refuse: under D-222 a person links their account by signing in with
    GitHub.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}
  alias EhosWeb.GitHubAccountsLive

  @doc """
  `GET /api/v1/me/github-accounts`: the caller's own GitHub accounts, and no run to claim one
  from.
  """
  @spec mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mine(conn, _params) do
    scope = conn.assigns.current_scope

    json(conn, %{
      accounts: Enum.map(GitHubAccounts.mine(scope), &shown/1),
      claimable: GitHubAccounts.claimable(scope)
    })
  end

  @doc "`POST /api/v1/me/github-accounts`: refuses, since D-222 ended claims."
  @spec claim(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def claim(conn, _params) do
    {:error, :forbidden} =
      GitHubAccounts.claim(conn.assigns.current_scope, conn.body_params["exchange"])

    refuse(conn, :forbidden, :forbidden, GitHubAccountsLive.refusal(:no_claims))
  end

  @doc """
  `GET /api/v1/github-accounts`: the claims of GitHub accounts that wait for a people manager,
  none since D-222.
  """
  @spec waiting(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def waiting(conn, _params) do
    case GitHubAccounts.waiting(conn.assigns.current_scope) do
      {:ok, []} ->
        json(conn, %{accounts: []})

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "You cannot see the claims that wait. Ask a person who manages role bindings for a " <>
            "role that grants ehos.people.manage."
        )
    end
  end

  @doc "`POST /api/v1/github-accounts/:id/confirm`: refuses, since D-222 ended confirmations."
  @spec confirm(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def confirm(conn, %{"id" => id}) do
    {:error, :forbidden} =
      GitHubAccounts.confirm(conn.assigns.current_scope, id, conn.body_params["github_id"])

    refuse(conn, :forbidden, :forbidden, GitHubAccountsLive.refusal(:no_claims))
  end

  @doc """
  `DELETE /api/v1/github-accounts/:id` and `/api/v1/me/github-accounts/:id`: removes a linked
  GitHub account.
  """
  @spec remove(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove(conn, %{"id" => id}) do
    case GitHubAccounts.remove(conn.assigns.current_scope, id) do
      {:ok, account} -> json(conn, %{account: shown(account)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp shown(%GitHubAccount{} = account) do
    %{
      id: account.id,
      person_id: account.person_id,
      github_id: account.github_id,
      login: account.login,
      linked_at: account.linked_at,
      proof: account.proof,
      removed_at: account.removed_at
    }
  end

  # The page's sentence where it fits a terminal; the page's other asks for a reload.
  defp refused(conn, :forbidden),
    do: refuse(conn, :forbidden, :forbidden, GitHubAccountsLive.refusal(:forbidden))

  defp refused(conn, :not_found),
    do:
      refuse(
        conn,
        :not_found,
        :not_found,
        "EHOS does not find this GitHub account. Somebody removed it, or no account has this id."
      )
end

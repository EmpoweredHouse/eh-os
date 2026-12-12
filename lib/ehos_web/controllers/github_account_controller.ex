defmodule EhosWeb.GitHubAccountController do
  @moduledoc """
  The GitHub accounts linked to people, through EHOS's API (D-110), by the same functions as the
  console's (`Ehos.DeploymentIdentities.GitHubAccounts`):

  - `GET /api/v1/me/github-accounts` lists one's own links, each with when it was made and how it
    was proved (D-222);
  - `DELETE /api/v1/me/github-accounts/:id` removes one's own;
  - `POST /api/v1/me/github-accounts/attempts` starts an attempt to link one's account by signing
    in with GitHub (D-222), and gives the console's address that `ehosctl` opens in the browser;
  - `GET /api/v1/me/github-accounts/attempts/:id` says how one's attempt stands;
  - `GET /api/v1/github-accounts` lists every link, for a people manager;
  - `DELETE /api/v1/github-accounts/:id` removes one, as a people manager.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}
  alias EhosWeb.GitHubAccountsLive

  @doc "`GET /api/v1/me/github-accounts`: the caller's own GitHub accounts."
  @spec mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mine(conn, _params) do
    json(conn, %{accounts: Enum.map(GitHubAccounts.mine(conn.assigns.current_scope), &shown/1)})
  end

  @doc """
  `POST /api/v1/me/github-accounts/attempts`: starts an attempt to link a GitHub account, with no
  console session; the console's page at `url` takes it in the browser.
  """
  @spec start_attempt(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def start_attempt(conn, _params) do
    case GitHubAccounts.start(conn.assigns.current_scope, session: nil) do
      {:ok, started} ->
        conn
        |> put_status(:created)
        |> json(%{
          attempt: %{
            id: started.id,
            outcome: :waiting,
            revoke_failed: false,
            expires_at: started.expires_at
          },
          url: url(~p"/github-accounts?attempt=#{started.id}")
        })

      {:error, reason} ->
        refuse(conn, status(reason), reason, GitHubAccountsLive.link_refusal(reason))
    end
  end

  @doc "`GET /api/v1/me/github-accounts/attempts/:id`: how one's own attempt stands."
  @spec attempt(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def attempt(conn, %{"id" => id}) do
    case GitHubAccounts.attempt(conn.assigns.current_scope, id) do
      {:ok, attempt} ->
        json(conn, %{attempt: attempt})

      {:error, :not_found} ->
        refuse(
          conn,
          :not_found,
          :not_found,
          "EHOS does not find this attempt to link a GitHub account. It is another person's, " <>
            "or it ended more than an hour ago. Run ehosctl github link again."
        )
    end
  end

  @doc "`GET /api/v1/github-accounts`: every GitHub account linked to a person, for a people manager."
  @spec list(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def list(conn, _params) do
    case GitHubAccounts.list(conn.assigns.current_scope) do
      {:ok, accounts} ->
        json(conn, %{accounts: Enum.map(accounts, &shown/1)})

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "You cannot see the GitHub accounts of other people. Ask a person who manages role " <>
            "bindings for a role that grants ehos.people.manage."
        )
    end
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

  # As docs/refusals.md gives each reason its kind.
  defp status(reason) when reason in [:forbidden, :not_permitted], do: :forbidden
  defp status(:no_github_app), do: :conflict
  defp status(:too_many_attempts), do: :too_many_requests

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

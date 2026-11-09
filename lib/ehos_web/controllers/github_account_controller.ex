defmodule EhosWeb.GitHubAccountController do
  @moduledoc """
  Claims, confirms and removes the GitHub accounts linked to people through EHOS's API (D-110), by
  the same functions as the console's (`Ehos.DeploymentIdentities.GitHubAccounts`):

  - `GET /api/v1/me/github-accounts` lists one's own accounts, claimed or linked, and the refused
    runs one may claim an account from;
  - `POST /api/v1/me/github-accounts` with `{"exchange": id}` claims the account a refused run
    names;
  - `DELETE /api/v1/me/github-accounts/:id` removes one's own;
  - `GET /api/v1/github-accounts` lists the claims waiting, each with the run it was claimed
    from, whether another person claims the same account and whether one may confirm it, for a
    people manager;
  - `POST /api/v1/github-accounts/:id/confirm` with `{"github_id": id}` confirms one, as a
    people manager who is not its person, or who is the only people manager (D-152);
  - `DELETE /api/v1/github-accounts/:id` removes one, as a people manager.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}
  alias EhosWeb.GitHubAccountsLive

  @doc """
  `GET /api/v1/me/github-accounts`: the caller's own GitHub accounts and the refused runs they may
  claim one from.
  """
  @spec mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mine(conn, _params) do
    scope = conn.assigns.current_scope

    json(conn, %{
      accounts: Enum.map(GitHubAccounts.mine(scope), &shown/1),
      claimable: GitHubAccounts.claimable(scope)
    })
  end

  @doc "`POST /api/v1/me/github-accounts`: claims the GitHub account a refused run names."
  @spec claim(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def claim(conn, _params) do
    case GitHubAccounts.claim(conn.assigns.current_scope, conn.body_params["exchange"]) do
      {:ok, account} ->
        conn |> put_status(:created) |> json(%{account: shown(account)})

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, "Only a person claims a GitHub account.")

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  @doc """
  `GET /api/v1/github-accounts`: the claims of GitHub accounts that wait for a people manager.
  """
  @spec waiting(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def waiting(conn, _params) do
    case GitHubAccounts.waiting(conn.assigns.current_scope) do
      {:ok, waiting} ->
        json(conn, %{
          accounts:
            Enum.map(waiting, fn %{
                                   account: account,
                                   run: run,
                                   contested: contested,
                                   confirmable: confirmable
                                 } ->
              account
              |> shown()
              |> Map.merge(%{
                person: %{id: account.person.id, email: account.person.email},
                run: run,
                contested: contested,
                confirmable: confirmable
              })
            end)
        })

      # The page shows the claims that wait only to a people manager, and refuses nothing.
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

  @doc "`POST /api/v1/github-accounts/:id/confirm`: confirms a claimed GitHub account."
  @spec confirm(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def confirm(conn, %{"id" => id}) do
    case GitHubAccounts.confirm(conn.assigns.current_scope, id, conn.body_params["github_id"]) do
      {:ok, account} -> json(conn, %{account: shown(account)})
      {:error, reason} -> refused(conn, reason)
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

  defp shown(%GitHubAccount{} = account) do
    %{
      id: account.id,
      person_id: account.person_id,
      github_id: account.github_id,
      login: account.login,
      claimed_at: account.claimed_at,
      confirmed_at: account.confirmed_at,
      confirmed_by_id: account.confirmed_by_id,
      removed_at: account.removed_at
    }
  end

  # The page's sentence (EhosWeb.GitHubAccountsLive) where it fits a terminal; the page's others
  # ask for a reload, or name what only the page does.
  defp refused(conn, :forbidden),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "You cannot confirm or remove this GitHub account. A person can remove their own " <>
          "account. For any other, ask a person who manages role bindings for a role that " <>
          "grants ehos.people.manage."
      )

  defp refused(conn, :not_found),
    do:
      refuse(
        conn,
        :not_found,
        :not_found,
        "EHOS does not find this GitHub account. Somebody removed it, or no account has this id."
      )

  defp refused(conn, :not_claimable),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :not_claimable,
        "You cannot claim from this run now. List the runs that you can claim, and choose one."
      )

  defp refused(conn, :changed),
    do:
      refuse(
        conn,
        :conflict,
        :changed,
        "The claim changed after you read it. Read the claims again, and then try again."
      )

  defp refused(conn, :self),
    do: refuse(conn, :conflict, :self, GitHubAccountsLive.refusal(:self))

  # The page refuses such a claim; the API removes it.
  defp refused(conn, :already_linked),
    do:
      refuse(
        conn,
        :conflict,
        :already_linked,
        "The GitHub account is already linked to another person. Remove this claim."
      )
end

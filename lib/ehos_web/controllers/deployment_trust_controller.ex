defmodule EhosWeb.DeploymentTrustController do
  @moduledoc """
  Lists, sets and removes an application's trusts of GitHub repositories through EHOS's API
  (D-110), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, by the same functions as the console's
  (`Ehos.DeploymentIdentities`):

  - `GET /api/v1/applications/:name/deployment-trusts` lists the trusts in force, and with
    `?removed=true` also the 100 newest removed ones;
  - `POST /api/v1/applications/:name/deployment-trusts` sets one, from `repository` (`owner/name`),
    `repository_owner_id`, `repository_id`, `refs`, and, if any, `environments`, `ref_protected`
    and `workflow`;
  - `DELETE /api/v1/applications/:name/deployment-trusts/:id` removes one.

  Setting and removing need `ehos.role_binding.manage` and `ehos.application.deploy` on the
  application; listing needs either.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse_changeset: 3]

  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{DeploymentIdentity, GitHubAccounts}

  @fields ~w(repository repository_owner_id repository_id refs environments ref_protected workflow)

  @doc """
  `GET /api/v1/applications/:name/deployment-trusts`: the application's trusts in force, and with
  `removed` the removed ones.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => application} = params) do
    removed? = params["removed"] == "true"

    case DeploymentIdentities.list(conn.assigns.current_scope, application, removed: removed?) do
      {:ok, trusts} -> json(conn, %{application: application, trusts: Enum.map(trusts, &shown/1)})
      {:error, reason} -> refused(conn, reason, application)
    end
  end

  @doc """
  `POST /api/v1/applications/:name/deployment-trusts`: sets a trust of a GitHub repository.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"name" => application}) do
    attrs = Map.take(conn.body_params, @fields)

    case DeploymentIdentities.trust(conn.assigns.current_scope, application, attrs) do
      {:ok, trust} -> conn |> put_status(:created) |> json(%{trust: shown(trust)})
      {:error, reason} -> refused(conn, reason, application)
    end
  end

  @doc "`DELETE /api/v1/applications/:name/deployment-trusts/:id`: removes a trust."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => application, "id" => id}) do
    case DeploymentIdentities.untrust(conn.assigns.current_scope, application, id) do
      {:ok, trust} -> json(conn, %{trust: shown(trust)})
      {:error, reason} -> refused(conn, reason, application)
    end
  end

  defp shown(%DeploymentIdentity{} = trust) do
    %{
      id: trust.id,
      repository: trust.repository,
      repository_owner_id: trust.repository_owner_id,
      repository_id: trust.repository_id,
      refs: trust.refs,
      environments: trust.environments,
      ref_protected: trust.ref_protected,
      workflow: trust.workflow,
      warnings: DeploymentIdentity.warnings(trust) ++ app_warning(),
      created_by_id: trust.created_by_id,
      created_at: trust.inserted_at,
      removed_by_id: trust.removed_by_id,
      removed_at: trust.removed_at
    }
  end

  # D-222: without a GitHub App no one links the account that starts a run, so `ehosctl trust`
  # warns as the console does.
  defp app_warning, do: if(GitHubAccounts.app?(), do: [], else: [:no_github_app])

  defp refused(conn, %Ecto.Changeset{} = changeset, _application),
    do: refuse_changeset(conn, :unprocessable_entity, changeset)

  defp refused(conn, :forbidden, application) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Setting and removing #{application}'s trusts needs ehos.role_binding.manage and " <>
        "ehos.application.deploy on it; seeing them needs either."
    )
  end

  defp refused(conn, :too_many_trusts, application) do
    refuse(
      conn,
      :conflict,
      :too_many_trusts,
      "#{application} has as many trusts in force as it may have; remove one first."
    )
  end

  defp refused(conn, :not_found, application) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "No application is named #{application}, or it has no such trust in force."
    )
  end
end

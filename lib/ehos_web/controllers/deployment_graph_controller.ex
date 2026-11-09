defmodule EhosWeb.DeploymentGraphController do
  @moduledoc """
  Answers a deployment's graph documents (D-134), as the console's page of a deployment's domain
  draws them (`EhosWeb.DeploymentGraphLive`):

  - `GET /api/v1/applications/:name/deployments/:id/graph`: what the deployment carried, each
    document's `kind` (`domain`, `contract` or `process`), its `name` (a contract's or a process
    module's id; `null` for a domain), its `domain` and its domain's `module`, the domains first;
  - `GET /api/v1/applications/:name/deployments/:id/graph/:kind/:ref`: one of them, the `graph.v1`
    document as EHOS kept it, named as `EhOsContract.GraphRenderer.Loader` names it: a domain by
    its module, a contract or a process module by its id.

  For whoever may see the application in that deployment's environment, as its box in the landscape
  is (`Ehos.Deployments.graph_deployment/3`), which records a refused read of a deployment that is
  there, and nothing else.

  | Status | When |
  | --- | --- |
  | 200 | `application`, `environment`, `deployment`, its `state`, `later_active` (the id of a later deployment active there, or `null`), and `documents`; or the document asked for |
  | 404 | The id is no deployment of that application, the caller may not see it, or it carried no such document: alike, so that asking tells nothing |
  """

  use EhosWeb, :controller

  alias Ehos.Deployments
  alias Ehos.Landscape

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @kinds %{"domain" => :domain, "contract" => :contract, "process" => :process}

  @doc """
  `GET /api/v1/applications/:name/deployments/:id/graph`: the graph documents the deployment
  carried.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => name, "id" => id}) do
    case Deployments.graph_deployment(conn.assigns.current_scope, name, id) do
      {:ok, deployment, later} ->
        json(conn, %{
          application: deployment.application.name,
          environment: deployment.environment.name,
          deployment: deployment.id,
          state: deployment.state,
          later_active: later && later.id,
          documents: Landscape.index(deployment.id)
        })

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  @doc """
  `GET /api/v1/applications/:name/deployments/:id/graph/:kind/:ref`: one graph document the
  deployment carried.
  """
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name, "id" => id, "kind" => kind, "ref" => ref}) do
    with {:ok, kind} <- Map.fetch(@kinds, kind),
         {:ok, deployment, _later} <-
           Deployments.graph_deployment(conn.assigns.current_scope, name, id),
         {:ok, json} <- Landscape.document_json(deployment.id, {kind, ref}) do
      # As EHOS keeps it, not decoded and encoded again.
      conn |> put_resp_content_type("application/json") |> send_resp(200, json)
    else
      _none -> not_found(conn)
    end
  end

  defp not_found(conn),
    do:
      refuse(
        conn,
        :not_found,
        :not_found,
        "That application has no such deployment you may see, or it carried no such graph document."
      )
end

defmodule EhosWeb.LandscapeController do
  @moduledoc """
  `GET /api/v1/environments/:name/landscape`: the environment's landscape, the picture of its
  applications as one system, joined from the graph documents each application's latest `active`
  deployment there carried, for the applications the caller may see there (D-123, #791,
  `Ehos.Landscape.of_environment/2`). Nothing is joined ahead of the read, kept after it, or
  recorded.

  | Status | When |
  | --- | --- |
  | 200 | `environment`; `landscape`, the document `eh_os_contract_graph`'s canvas draws; and `beside`, what the picture leaves out: `no_active_deployment`, `no_documents`, `unread_versions` (each application with the versions of the format EHOS did not read) and `quiet_domains` (each application and domain with nothing published or subscribed) |
  | 403 | The caller may see no application there, or names no environment and holds `ehos.application.deploy` and `ehos.application.register` nowhere at the whole platform; recorded as `deployment.read`, so a name is not learned by asking |
  | 404 | No environment has that name, to a caller who holds either at the whole platform, or none the pipeline's credential may name (D-110) |

  A caller who may see an application there, none of which is deployed there, gets an empty picture
  with nothing beside it (`Ehos.Deployments.landscape_environment/2`).
  """

  use EhosWeb, :controller

  alias Ehos.Deployments
  alias Ehos.Landscape

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc false
  def show(conn, %{"name" => name}) do
    scope = conn.assigns.current_scope

    case Deployments.landscape_environment(scope, name) do
      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, "There is no environment of that name.")

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading #{name}'s landscape needs ehos.application.deploy or " <>
            "ehos.application.register for an application there."
        )

      {:ok, environment} ->
        landscape = Landscape.of_environment(scope, environment)

        json(conn, %{
          environment: environment.name,
          landscape: landscape.landscape,
          beside: Map.delete(landscape, :landscape)
        })
    end
  end
end

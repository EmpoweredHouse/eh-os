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
  | 404 | No environment the caller can name has that name (`Ehos.Environments.visible_named/2`) |

  A caller who may see no application there gets an empty picture with nothing beside it.
  """

  use EhosWeb, :controller

  alias Ehos.Environments
  alias Ehos.Landscape

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc false
  def show(conn, %{"name" => name}) do
    scope = conn.assigns.current_scope

    case Environments.visible_named(scope, name) do
      nil ->
        refuse(conn, :not_found, :not_found, "There is no environment of that name.")

      environment ->
        landscape = Landscape.of_environment(scope, environment)

        json(conn, %{
          environment: environment.name,
          landscape: landscape.landscape,
          beside: Map.delete(landscape, :landscape)
        })
    end
  end
end

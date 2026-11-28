defmodule EhosWeb.LandscapeController do
  @moduledoc """
  `GET /api/v1/environments/:name/landscape`: answers the environment's landscape, the picture of
  its applications as one system, joined from the graph documents each application's latest
  `active` deployment there carried, for the applications the caller may see there (D-123,
  `Ehos.Deployments.landscape_of_environment/2`). Nothing is joined ahead of the read, kept after
  it, or recorded.

  | Status | When |
  | --- | --- |
  | 200 | `environment`; `landscape`, the document `ehos_contract_graph`'s canvas draws, whose `nodes.application` are the applications whose `active` deployment carried no document EHOS reads, each a box nothing describes; `deployments`, the deployment each drawn application's box comes from, by application, whose documents `GET /api/v1/applications/:name/deployments/:id/graph` lists; `events`, for each publisher the caller may see there, each of its names, `state` `in_force` with its `fields` and `idempotent_on` or `declared` by its documents alone with both null, its `readers` the caller may see, each `granted` or `declared`, and `hidden_readers`, how many applications the caller may not see are granted it, none named (D-41); and `beside`, what the picture leaves out or does not say: `no_active_deployment`; `no_documents`, the applications whose `active` deployment carried no documents, drawn as boxes nothing describes and named here for `ehosctl`; `unread_versions` (each application with the versions of the format EHOS did not read); `hidden_applications`, how many applications with an `active` deployment there the caller may not see, none of them named, of those the environment may hold, an ephemeral environment its own application's alone; and `quiet_domains`, always empty, since every domain has a box, kept for `ehosctl` 0.23.0 and earlier, which require it |
  | 403 | The caller may see no application there, or names no environment and holds `ehos.application.deploy` and `ehos.application.register` nowhere at the whole platform; recorded as `deployment.read`, so a name is not learned by asking |
  | 404 | No environment has that name, to a caller who holds either at the whole platform |

  A caller who may see an application there, none of which is deployed there, gets an empty picture
  with nothing beside it (`Ehos.Deployments.landscape_environment/2`).

  `GET /api/v1/landscape/environments`: the environments whose landscape the caller may read, as
  the console's landscape page offers them, for `ehosctl landscape` without `--env`
  (`Ehos.Deployments.listed_landscapes/1`).

  | Status | When |
  | --- | --- |
  | 200 | `environments`, each with its `name` and `type`, by name; none to a caller who holds either capability only where no environment is; nothing recorded |
  | 403 | The caller holds `ehos.application.deploy` and `ehos.application.register` nowhere; recorded as `deployment.read` |
  """

  use EhosWeb, :controller

  alias Ehos.Deployments
  alias EhosWeb.LandscapeLive

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc """
  `GET /api/v1/landscape/environments`: the environments whose landscape the caller may read.
  """
  @spec environments(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def environments(conn, _params) do
    case Deployments.listed_landscapes(conn.assigns.current_scope) do
      {:ok, environments} ->
        json(conn, %{
          environments: for(e <- environments, do: %{name: e.name, type: e.type})
        })

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, LandscapeLive.refusal(:none, nil))
    end
  end

  @doc "`GET /api/v1/environments/:name/landscape`: the environment's landscape."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name}) do
    case Deployments.landscape_environment(conn.assigns.current_scope, name) do
      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, LandscapeLive.refusal(:not_found, name))

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, LandscapeLive.refusal(:forbidden, name))

      {:ok, environment, held} ->
        landscape = Deployments.landscape_of_environment({:held, held}, environment)

        json(conn, %{
          environment: environment.name,
          landscape: landscape.landscape,
          deployments: landscape.deployments,
          events: landscape.events,
          # #900: every domain has a box, so none is left out for being quiet; ehosctl 0.23.0
          # and earlier refuse an answer without the list.
          beside:
            landscape
            |> Map.drop([:landscape, :drawn, :deployments, :events])
            |> Map.put(:quiet_domains, [])
        })
    end
  end
end

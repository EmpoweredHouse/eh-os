defmodule EhosWeb.EventsController do
  @moduledoc """
  `GET /api/v1/environments/:name/events`: the integration events in force in the environment, for
  the applications the caller may see there (D-41, `Ehos.Deployments.events_in_force/2`): what the
  version in force of each publishes, and what it subscribes to of other applications. A version
  in force there was approved, so these are the events granted there. Nothing is recorded.

  | Status | When |
  | --- | --- |
  | 200 | `environment`; `applications`, by name, each with `name`, `publishes` (each event's `name`, its `fields`, each `name: type`, and its `idempotent_on`) and `subscribes` (the names of the events of other applications it takes in). An application whose version in force names neither is left out |
  | 403 | The caller may see no application there, or names no environment and holds `ehos.application.deploy` and `ehos.application.register` nowhere at the whole platform; recorded as `deployment.read`, so a name is not learned by asking |
  | 404 | No environment has that name, to a caller who holds either at the whole platform |
  """

  use EhosWeb, :controller

  alias Ehos.Deployments
  alias EhosWeb.LandscapeLive

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc "`GET /api/v1/environments/:name/events`: the integration events in force there."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => name}) do
    case Deployments.events_in_force(conn.assigns.current_scope, name) do
      {:ok, environment, applications} ->
        json(conn, %{
          environment: environment.name,
          applications:
            for application <- applications do
              %{
                name: application.application,
                publishes: application.publishes,
                subscribes: application.subscribes
              }
            end
        })

      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, LandscapeLive.refusal(:not_found, name))

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, LandscapeLive.refusal(:forbidden, name))
    end
  end
end

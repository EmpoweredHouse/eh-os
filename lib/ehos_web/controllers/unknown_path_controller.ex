defmodule EhosWeb.UnknownPathController do
  @moduledoc """
  Refuses a call to a path EHOS's API does not have: the router's last route under `/api/v1` and
  `/api`, which answers it as the API refuses, `no_route`, rather than with the error page an
  unrouted path gets. The code is its own, not `not_found`, so `ehosctl` tells a route this EHOS
  lacks, which a later EHOS may have, from something a route did not find. It runs behind
  `EhosWeb.Plugs.APIAuth`, so a caller with no credential is refused 401 as on any route, and
  learns nothing about which paths exist.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc "Refuses a call under `/api/v1` or `/api` that no route matches: `404` with `no_route`."
  @spec no_route(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def no_route(conn, _params) do
    refuse(
      conn,
      :not_found,
      :no_route,
      "EHOS's API has no route #{conn.method} #{conn.request_path}. GET /api/v1 lists the routes that it has."
    )
  end

  @doc "Whether `route`, as `Phoenix.Router.routes/1` gives it, is this last route rather than one of the API."
  @spec route?(map()) :: boolean()
  def route?(route), do: route.plug == __MODULE__
end

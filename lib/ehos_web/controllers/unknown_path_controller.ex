defmodule EhosWeb.UnknownPathController do
  @moduledoc """
  A call to a path EHOS's API does not have (#1147): the router's last route under `/api/v1` and
  `/api`, which answers it as the API refuses, `not_found`, rather than with the plain-text page an
  unrouted path gets. It runs behind `EhosWeb.Plugs.APIAuth`, so a caller with no credential is
  refused 401 as on any route, and learns nothing about which paths exist.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  @doc false
  def not_found(conn, _params) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "EHOS's API has no route #{conn.method} #{conn.request_path}. GET /api/v1 lists the routes that it has."
    )
  end
end

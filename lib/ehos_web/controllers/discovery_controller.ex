defmodule EhosWeb.DiscoveryController do
  @moduledoc """
  `GET /api/v1`: what this EHOS is and what it works with (D-91), for any credential for its API:
  a person's, an application's workload's (D-81), which is a client of the API too, and an agent's
  once agents hold credentials (D-31). It needs no capability: it says nothing about what the installation
  holds, only which build it runs, the interfaces it produces and accepts, the versions of other
  components it requires, and the routes of `/api/v1`.

  `ehosctl` reads it to say whether this installation accepts it, and to say which command a route
  this EHOS lacks belongs to before calling it. The routes are read from the router, so a route
  added is listed without anyone remembering to; the rest is `Ehos.Version.describe/1`, which a
  release's `release.json` is written from too.
  """

  use EhosWeb, :controller

  @prefix "/api/v1"

  @doc false
  def show(conn, _params) do
    json(conn, Map.put(Ehos.Version.describe(), "routes", routes()))
  end

  @doc "The routes of `/api/v1`, each as its method and path, in path order."
  @spec routes() :: [%{String.t() => String.t()}]
  def routes do
    EhosWeb.Router
    |> Phoenix.Router.routes()
    |> Enum.filter(&String.starts_with?(&1.path, @prefix <> "/"))
    # The last route, which refuses a path the API does not have, is no route of it.
    |> Enum.reject(&(&1.verb == :*))
    |> Enum.map(&%{"method" => &1.verb |> Atom.to_string() |> String.upcase(), "path" => &1.path})
    |> Enum.uniq()
    |> Enum.sort_by(&{&1["path"], &1["method"]})
  end
end

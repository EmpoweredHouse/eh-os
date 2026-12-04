defmodule Ehos.Mcp.Health do
  @moduledoc """
  The `mcp` role's probes, on a port of their own that no Service carries: `GET /health/live` and
  `GET /health/ready`, each 200 while the node runs. A role that EHOS does not answer stays ready:
  it answers 503 to each call until EHOS does.
  """

  use Plug.Router

  plug :match
  plug :dispatch

  get("/health/live", do: send_resp(conn, 200, "ok"))
  get("/health/ready", do: send_resp(conn, 200, "ok"))
  match(_, do: send_resp(conn, 404, "not found"))
end

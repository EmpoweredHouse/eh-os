defmodule Ehos.Gateway.Health do
  @moduledoc """
  The data gateway's probes, on a port of their own that no Service carries: `GET /health/live`
  and `GET /health/ready`, each 200 while the node runs. A gateway the governance plane does not
  answer stays ready, since its open tunnels still work (D-149).
  """

  use Plug.Router

  plug :match
  plug :dispatch

  get("/health/live", do: send_resp(conn, 200, "ok"))
  get("/health/ready", do: send_resp(conn, 200, "ok"))
  match(_, do: send_resp(conn, 404, "not found"))
end

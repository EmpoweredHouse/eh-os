defmodule Ehos.Relay.Health do
  @moduledoc """
  The data relay's probes, on a port of their own that no Service carries (D-194):

    * `GET /health/live` — 200 while the node runs;
    * `GET /health/admitted` — 200 once no listed instance refuses a data session's role from this
      pod by its `pg_hba` (`Ehos.Relay.Admission`), 503 before. The pod's startup probe, so a new
      relay pod takes the gateway's connections only once the instances admit it.
  """

  use Plug.Router, copy_opts_to_assign: :relay

  alias Ehos.Relay.Admission

  plug :match
  plug :dispatch

  get "/health/live" do
    send_resp(conn, 200, "ok")
  end

  get "/health/admitted" do
    case Admission.current().refusing(conn.assigns.relay[:settings]) do
      [] -> send_resp(conn, 200, "ok")
      _refusing -> send_resp(conn, 503, "not admitted yet")
    end
  end

  match(_, do: send_resp(conn, 404, "not found"))
end

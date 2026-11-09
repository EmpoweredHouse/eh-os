defmodule EhosWeb.Health do
  @moduledoc """
  Answers the endpoints the cluster probes, served on their own internal port.

  They are kept off the public endpoint on purpose: health endpoints are read only by the platform
  and are never reachable from outside (docs/architecture/cross-cutting/properties.md). The port
  is not part of the Service or the Ingress, only of the pod's probes.

    * `GET /health/live` answers 200 while the node runs.
    * `GET /health/ready` answers 200 when the configured `Ehos.Health` is, and 503 with the reason
      otherwise.
  """

  use Plug.Router

  plug :match
  plug :dispatch

  get "/health/live" do
    send_resp(conn, 200, "ok")
  end

  get "/health/ready" do
    case Ehos.Health.current().ready() do
      :ok -> send_resp(conn, 200, "ok")
      {:error, reason} -> send_resp(conn, 503, reason)
    end
  end

  match _ do
    send_resp(conn, 404, "not found")
  end
end

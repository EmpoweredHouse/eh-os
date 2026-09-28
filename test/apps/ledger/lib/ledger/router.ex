defmodule Ledger.Router do
  @moduledoc """
  `POST /api/commands/<capability>` with a bearer credential, verified by `EhOsContract.Auth.Plug`
  and dispatched by `EhOsContract.Plug`. `GET /health/ready` answers 200 once the application
  holds EHOS's keys, from its own table or from EHOS.
  """

  use Plug.Router

  plug :match
  plug :dispatch

  get "/health/ready" do
    if EhOsContract.Auth.ready?(),
      do: send_resp(conn, 200, "ready"),
      else: send_resp(conn, 503, "no keys")
  end

  forward "/api", to: Ledger.Api

  match _ do
    send_resp(conn, 404, "not found")
  end
end

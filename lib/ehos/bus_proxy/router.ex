defmodule Ehos.BusProxy.Router do
  @moduledoc """
  The bus proxy's HTTP interface, version 1 (D-210; `docs/bus-proxy.md`):

    * `POST /v1/publish` — a batch of messages (`Ehos.BusProxy.Publish`);
    * `POST /v1/fetch` — the next messages of a durable consumer (`Ehos.BusProxy.Consume`);
    * `POST /v1/ack` — a message's acknowledgement;
    * `GET /health/live` — 200 while the node runs;
    * `GET /health/ready` — 200 while the proxy is connected to NATS, 503 before.

  Every body is JSON. A refusal is `{"error": {"reason": …, "message": …}}`, its status a 4xx for an
  error a new try does not correct and 503 for one it does. A body longer than its route takes is
  refused unread, with 413; a publish beyond those the proxy serves at once, with 503.
  """

  use Plug.Router, copy_opts_to_assign: :proxy

  alias Ehos.BusProxy.{Consume, Nats, Proxy, Publish}

  # A fetch or an acknowledgement is a few names.
  @small_body 64 * 1024

  plug :match
  plug :dispatch

  post "/v1/publish" do
    proxy = conn.assigns.proxy

    if :atomics.add_get(proxy.publishing, 1, 1) > proxy.max_publishing do
      :atomics.sub(proxy.publishing, 1, 1)

      refused(
        conn,
        {:refused, 503, "busy", "the proxy is serving as many publishes as it may; try again"}
      )
    else
      try do
        served(conn, Publish.max_body_bytes(), &Publish.publish(proxy, &1))
      after
        :atomics.sub(proxy.publishing, 1, 1)
      end
    end
  end

  post "/v1/fetch" do
    served(conn, @small_body, &Consume.fetch(conn.assigns.proxy, &1))
  end

  post "/v1/ack" do
    served(conn, @small_body, &Consume.ack(conn.assigns.proxy, &1))
  end

  get "/health/live" do
    send_resp(conn, 200, "ok")
  end

  get "/health/ready" do
    if Nats.current().connected?(conn.assigns.proxy.connection),
      do: send_resp(conn, 200, "ok"),
      else: send_resp(conn, 503, "not connected to NATS")
  end

  match _ do
    refused(conn, {:refused, 404, "not_found", "no such route; the routes are under /v1"})
  end

  defp served(conn, limit, fun) do
    case body(conn, limit) do
      {:ok, decoded, conn} -> answer(conn, fun.(decoded))
      {:refused, conn, refusal} -> refused(conn, refusal)
    end
  end

  defp body(conn, limit) do
    case Plug.Conn.read_body(conn, length: limit, read_length: min(limit, 1_048_576)) do
      {:ok, body, conn} ->
        decoded(conn, body)

      {:more, _partial, conn} ->
        {:refused, conn, too_large(limit)}

      {:error, _reason} ->
        {:refused, conn, {:refused, 400, "invalid", "the body could not be read"}}
    end
  end

  defp decoded(conn, body) do
    case Jason.decode(body) do
      {:ok, decoded} -> {:ok, decoded, conn}
      {:error, _reason} -> {:refused, conn, {:refused, 400, "invalid", "the body is not JSON"}}
    end
  end

  defp too_large(limit),
    do:
      {:refused, 413, "too_large", "the body is longer than the #{limit} bytes this route takes"}

  defp answer(conn, {:ok, body}), do: json(conn, 200, body)
  defp answer(conn, {:refused, _status, _reason, _message} = refusal), do: refused(conn, refusal)

  @spec refused(Plug.Conn.t(), Proxy.refusal() | {:refused, 404, String.t(), String.t()}) ::
          Plug.Conn.t()
  defp refused(conn, {:refused, status, reason, message}),
    do: json(conn, status, %{"error" => %{"reason" => reason, "message" => message}})

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end

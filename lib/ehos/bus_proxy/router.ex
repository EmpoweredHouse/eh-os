defmodule Ehos.BusProxy.Router do
  @moduledoc """
  The bus proxy's HTTP interface, version 1 (D-210; `docs/bus-proxy.md`):

    * `POST /v1/publish` — a batch of messages (`Ehos.BusProxy.Publish`);
    * `POST /v1/fetch` — the next messages of a durable consumer (`Ehos.BusProxy.Consume`);
    * `POST /v1/ack` — a message's acknowledgement;
    * `GET /health/live` — 200 while the node runs;
    * `GET /health/ready` — 200 while the proxy is connected to NATS, 503 before.

  The body of each call is JSON, as is each answer but a probe's. A refusal is
  `{"error": {"reason": …, "message": …}}`, its status a 4xx for an error a new try does not correct
  and 503 for one it does. A body longer than its route takes is refused with 413 once that much
  was read, one nested deeper than 32 levels with 400 before it is decoded, and one that does not
  arrive within 30 seconds with 503; a publish beyond those the proxy serves at once, with 503.
  """

  use Plug.Router, copy_opts_to_assign: :proxy

  alias Ehos.BusProxy.{Consume, Depth, Nats, Proxy, Publish}

  # A fetch or an acknowledgement is a few names.
  @small_body 64 * 1024
  # How long a body may take to arrive, and how much of it is read at a time.
  @body_ms 30_000
  @piece 1_048_576
  # A message's payload is a JSON object of fields, inside the batch's object and list.
  @max_depth 32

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
      {:refused, nil, refusal} -> conn |> close() |> refused(refusal)
      {:refused, read, refusal} -> refused(read, refusal)
    end
  end

  # A body read only in part leaves the connection unusable for another request.
  defp close(conn), do: put_resp_header(conn, "connection", "close")

  defp body(conn, limit) do
    deadline = System.monotonic_time(:millisecond) + @body_ms
    read(conn, limit, deadline, {[], 0})
  end

  # A body is read in pieces, all within one deadline, so a client that sends slowly holds the
  # proxy, and a publish's place among those served at once, for no longer.
  defp read(conn, limit, deadline, {taken, size}) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 1)

    conn
    |> Plug.Conn.read_body(length: @piece, read_length: @piece, read_timeout: remaining)
    |> piece(limit, deadline, {taken, size})
  end

  defp piece({:ok, data, conn}, limit, _deadline, {taken, size}) do
    if size + byte_size(data) > limit,
      do: {:refused, conn, too_large(limit)},
      else: decoded(conn, IO.iodata_to_binary([taken, data]))
  end

  defp piece({:more, data, conn}, limit, deadline, {taken, size}) do
    size = size + byte_size(data)

    if size > limit,
      do: {:refused, conn, too_large(limit)},
      else: read(conn, limit, deadline, {[taken, data], size})
  end

  defp piece({:error, :timeout}, _limit, _deadline, _taken) do
    {:refused, nil,
     {:refused, 503, "unavailable",
      "the body did not arrive within #{div(@body_ms, 1000)} seconds; try again"}}
  end

  defp piece({:error, _reason}, _limit, _deadline, _taken),
    do: {:refused, nil, {:refused, 400, "invalid", "the body could not be read"}}

  # The depth is bounded before the body is decoded: a body of the largest size nested deeply
  # takes gigabytes to decode.
  defp decoded(conn, body) do
    with true <- Depth.within?(body, @max_depth),
         {:ok, decoded} <- Jason.decode(body) do
      {:ok, decoded, conn}
    else
      false ->
        {:refused, conn,
         {:refused, 400, "invalid", "the body nests deeper than #{@max_depth} levels"}}

      {:error, _reason} ->
        {:refused, conn, {:refused, 400, "invalid", "the body is not JSON"}}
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

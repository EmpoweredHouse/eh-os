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
  and 503 for one it does. A body that does not say its length is refused unread with 411, one
  longer than its route takes with 413, one nested deeper than 32 levels with 400 before it is
  decoded, and one that does not arrive within the proxy's `body_ms` (30 seconds) with 503; a
  publish beyond those the proxy serves at once, with 503.
  """

  use Plug.Router, copy_opts_to_assign: :proxy

  alias Ehos.BusProxy.{Consume, Depth, Nats, Proxy, Publish}

  # A fetch or an acknowledgement is a few names.
  @small_body 64 * 1024
  # How much of a body is read at a time.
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
      {:refused, read, {:refused, 413, _, _} = refusal} -> read |> close() |> refused(refusal)
      {:refused, read, refusal} -> refused(read, refusal)
    end
  end

  # A body read only in part, or not at all, leaves the connection unusable for another request.
  defp close(conn), do: put_resp_header(conn, "connection", "close")

  # A body must say its length, which is checked before anything is read: a chunked body is read
  # chunk by chunk, each with a wait of its own, so no deadline would hold for it.
  defp body(conn, limit) do
    with {:ok, length} <- declared(conn),
         :ok <- within(length, limit) do
      deadline = System.monotonic_time(:millisecond) + conn.assigns.proxy.body_ms
      read(conn, limit, deadline, {[], 0})
    end
  end

  defp declared(conn) do
    with [] <- get_req_header(conn, "transfer-encoding"),
         [value] <- get_req_header(conn, "content-length"),
         {length, ""} <- Integer.parse(value) do
      {:ok, length}
    else
      _other ->
        {:refused, nil,
         {:refused, 411, "length_required", "the body must say its length in content-length"}}
    end
  end

  defp within(length, limit) when length > limit, do: {:refused, nil, too_large(limit)}
  defp within(_length, _limit), do: :ok

  # A body is read in pieces, all within one deadline, so a client that sends slowly holds the
  # proxy, and a publish's place among those served at once, for no longer. Bandit raises when a
  # read waits past its timeout.
  defp read(conn, limit, deadline, {taken, size}) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 1)
    piece = min(@piece, limit + 1)

    conn
    |> Plug.Conn.read_body(length: piece, read_length: piece, read_timeout: remaining)
    |> piece(limit, deadline, {taken, size})
  rescue
    error in Bandit.HTTPError ->
      if error.plug_status == :request_timeout,
        do: piece({:error, :timeout}, limit, deadline, {taken, size}),
        else: reraise(error, __STACKTRACE__)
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
    {:refused, nil, {:refused, 503, "unavailable", "the body did not arrive in time; try again"}}
  end

  defp piece({:error, _reason}, _limit, _deadline, _taken),
    do: {:refused, nil, {:refused, 400, "invalid", "the body could not be read"}}

  # The depth is bounded before the body is decoded: a body of the largest size nested deeply
  # takes gigabytes to decode.
  defp decoded(conn, body) do
    with true <- Depth.within?(body, @max_depth),
         {:ok, decoded} <- json(body) do
      {:ok, decoded, conn}
    else
      false ->
        {:refused, conn,
         {:refused, 400, "invalid", "the body nests deeper than #{@max_depth} levels"}}

      {:error, _reason} ->
        {:refused, conn, {:refused, 400, "invalid", "the body is not JSON"}}
    end
  end

  # An integer of millions of digits passes Jason and fails in the runtime.
  defp json(body) do
    Jason.decode(body)
  rescue
    _limit in [SystemLimitError, ArgumentError] -> {:error, :invalid}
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

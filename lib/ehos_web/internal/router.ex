defmodule EhosWeb.Internal.Router do
  @moduledoc """
  The data gateway's two calls on the internal listener (D-149, `EhosWeb.Internal`), each with
  the gateway's projected service-account token as a bearer token:

    * `POST /internal/v1/tunnels` resolves a tunnel a client opens, `{"session", "key", "replica",
      "tunnel"}`: 200 with its `target` (`host`, `port`) and `expiresAt`, or a refusal, 403
      `refused`, 409 `ended` with its `endReason`, 429 `too_many`.
    * `POST /internal/v1/checks` takes a replica's tunnels, `{"replica", "open", "closed"}`, each a
      list of `{"tunnel", "session"}`, and optionally `"asOf"`, when the replica took the report
      (ISO 8601 with an offset; a slot's grace counts from the earlier of it and the request's
      arrival): 200 with the sessions to `close`, each with its `endReason`, and the closes
      `acknowledged`.

  Anything else, and a request whose token is not the gateway's, is answered 404 or 401 before any
  work.
  """

  use Plug.Router, copy_opts_to_assign: :internal

  alias Ehos.DataAccess
  alias Ehos.DataAccess.GatewayTokens

  plug :received
  plug :gateway_only
  plug :match
  plug Plug.Parsers, parsers: [:json], json_decoder: Jason, length: 262_144
  plug :dispatch

  @impl true
  def init(opts),
    do: Keyword.validate!(opts, [:repo, :ending, :audience, :account, tokens: GatewayTokens])

  post "/internal/v1/tunnels" do
    case DataAccess.resolve_tunnel(conn.body_params, on(conn)) do
      {:ok, target} ->
        json(conn, 200, %{
          target: %{host: target.host, port: target.port},
          expiresAt: target.expires_at
        })

      {:error, :refused} ->
        json(conn, 403, %{refused: "refused"})

      {:error, :too_many} ->
        json(conn, 429, %{refused: "too_many"})

      {:error, {:ended, reason}} ->
        json(conn, 409, %{refused: "ended", endReason: reason})
    end
  end

  post "/internal/v1/checks" do
    case DataAccess.check_tunnels(conn.body_params, on(conn)) do
      {:ok, answer} ->
        json(conn, 200, %{
          close: Enum.map(answer.close, &%{session: &1.session, endReason: &1.end_reason}),
          acknowledged: answer.acknowledged
        })

      {:error, :invalid} ->
        json(conn, 400, %{refused: "invalid"})
    end
  end

  match _ do
    json(conn, 404, %{refused: "not_found"})
  end

  # D-149: the gateway's token, reviewed by the API server, before anything else is read.
  defp gateway_only(conn, _opts) do
    opts = conn.assigns.internal

    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         true <-
           GatewayTokens.gateway?(token, opts[:audience], opts[:account], name: opts[:tokens]) do
      conn
    else
      _not_the_gateway -> conn |> json(401, %{refused: "unauthenticated"}) |> halt()
    end
  end

  defp on(conn),
    do:
      Keyword.put(
        Keyword.take(conn.assigns.internal, [:repo, :ending]),
        :received,
        conn.private.received
      )

  # D-149: when the request arrived, before its token is reviewed, which a check's grace counts
  # from.
  defp received(conn, _opts), do: put_private(conn, :received, DateTime.utc_now())

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end

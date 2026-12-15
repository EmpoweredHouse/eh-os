defmodule EhosWeb.Internal.Router do
  @moduledoc """
  The calls of the internal listener (D-149, D-214, `EhosWeb.Internal`), each with its caller's
  projected service-account token as a bearer token. The data gateway's account reaches its two
  calls, and the `mcp` role's account its two, each never the other's:

    * `POST /internal/v1/tunnels`, the gateway's, resolves a tunnel a client opens, `{"session",
      "key", "replica", "tunnel"}`: 200 with its `target` (`host`, `port`) and `expiresAt`, or a
      refusal, 403 `refused`, 409 `ended` with its `endReason`, 429 `too_many`.
    * `POST /internal/v1/checks`, the gateway's, takes a replica's tunnels, `{"replica", "asOf",
      "open", "closed"}`, `asOf` when the replica took the report by its own clock (ISO 8601),
      each list of `{"tunnel", "session"}`: 200 with the sessions to `close`, each with its
      `endReason`, and the closes `acknowledged`.
    * `POST /internal/v1/assistants/exchange`, the role's, exchanges a person's assistant token,
      `{"subject_token", "resource"}`, for a credential to the application at `resource`: 200 with
      RFC 8693's `access_token`, `issued_token_type`, `token_type` and `expires_in`, or 400 with
      its `error`, `invalid_request` or `invalid_grant`, or 429 `too_many_calls` past 120 granted
      a minute for the person and client on this node (`Ehos.SignIn.AssistantExchange`).
    * `POST /internal/v1/assistants/view`, the role's, reads the person's view of the environment
      their assistant token names (D-215), `{"subject_token"}`: 200 with its `environment` and
      `applications`, or 400 with its `error`, `invalid_request`, `invalid_grant` or
      `invalid_target`.

  A request whose token is neither caller's, or another caller's than its route's, or that names
  no route, is answered 401 before any work; a route asked with another method, 404.
  """

  use Plug.Router, copy_opts_to_assign: :internal

  alias Ehos.DataAccess
  alias Ehos.DataAccess.ServiceAccountTokens
  alias Ehos.SignIn.AssistantExchange
  alias Plug.Router.Utils

  # D-214: each route's caller; the listener answers one only to its own.
  @callers %{
    ["internal", "v1", "tunnels"] => :gateway,
    ["internal", "v1", "checks"] => :gateway,
    ["internal", "v1", "assistants", "exchange"] => :mcp,
    ["internal", "v1", "assistants", "view"] => :mcp
  }

  plug :received
  plug :callers_only
  plug :match
  plug Plug.Parsers, parsers: [:json], json_decoder: Jason, length: 524_288
  plug :dispatch

  @impl true
  def init(opts),
    do:
      Keyword.validate!(opts, [
        :repo,
        :ending,
        :audience,
        :account,
        mcp_repo: nil,
        mcp_account: nil,
        tokens: ServiceAccountTokens
      ])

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

  post "/internal/v1/assistants/exchange" do
    case AssistantExchange.exchange(conn.body_params, mcp_on(conn)) do
      {:ok, body} -> json(conn, 200, body)
      {:error, :too_many_calls} -> json(conn, 429, %{error: :too_many_calls})
      {:error, error} -> json(conn, 400, %{error: error})
    end
  end

  post "/internal/v1/assistants/view" do
    case AssistantExchange.view(conn.body_params, mcp_on(conn)) do
      # Encoded once, as it was measured against its bound (#2292).
      {:ok, view} -> conn |> put_resp_content_type("application/json") |> send_resp(200, view)
      {:error, error} -> json(conn, 400, %{error: error})
    end
  end

  match _ do
    json(conn, 404, %{refused: "not_found"})
  end

  # D-149, D-214: the caller's token, reviewed by the API server, before anything else is read;
  # a caller at another's route, or at no route, is refused as a stranger is. The path is decoded
  # as `match` decodes it, so `%63hecks` is the gateway's `checks` here too.
  defp callers_only(conn, _opts) do
    opts = conn.assigns.internal

    callers =
      Enum.reject([gateway: opts[:account], mcp: opts[:mcp_account]], &is_nil(elem(&1, 1)))

    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, account} <-
           ServiceAccountTokens.account(token, opts[:audience], Keyword.values(callers),
             name: opts[:tokens],
             peer: conn.remote_ip
           ),
         true <- route_of?(Utils.decode_path_info!(conn), caller(callers, account)) do
      conn
    else
      _not_this_routes_caller -> conn |> json(401, %{refused: "unauthenticated"}) |> halt()
    end
  end

  defp caller(callers, account),
    do: Enum.find_value(callers, fn {caller, named} -> named == account && caller end)

  defp route_of?(path, caller) do
    case Map.fetch(@callers, path) do
      {:ok, ^caller} -> true
      {:ok, _anothers} -> false
      :error -> false
    end
  end

  defp on(conn) do
    conn.assigns.internal
    |> Keyword.take([:repo, :ending])
    |> Keyword.put(:received, conn.private.received)
  end

  defp mcp_on(conn), do: [repo: conn.assigns.internal[:mcp_repo]]

  # D-149: when the request arrived, before its token is reviewed: a check applied after a later
  # one releases nothing that one reported (`Ehos.DataAccess.check_tunnels/2`).
  defp received(conn, _opts), do: put_private(conn, :received, DateTime.utc_now())

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end

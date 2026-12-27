defmodule EhosWeb.Internal.Router do
  @moduledoc """
  The calls of the internal listener (D-149, D-214, D-EI, `EhosWeb.Internal`), each with its
  caller's projected service-account token as a bearer token. The data gateway's account reaches
  its two calls, the `mcp` role's account its two, and the `ei` role's its four, each never
  another's:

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
    * `POST /internal/v1/ei/catalog`, the `ei` role's, decides what a recipient of the role reads,
      `{"subjectToken", "keyFingerprint", "environment", "application"}`, the last two both or
      neither (`Ehos.EiReads`): 200 with the `recipient` and the role's `answer`, or `{"error",
      "message"}`, 400 `invalid_request`, 401 `invalid_token`, 404 `not_exported`, 409
      `pseudonym_key_changed`, or 429 `rate_limited` with `retryAfter`, in seconds.
    * `POST /internal/v1/ei/feed`, the `ei` role's, decides a read of an application's domain
      feed in a production environment, `{"subjectToken", "keyFingerprint", "environment",
      "application", "after", "limit"}` (`Ehos.EiReads.feed/2`): 200 as the catalog's, or a refusal
      as the catalog's, and 409 `unknown_item` for an `after` the feed does not hold.
    * `POST /internal/v1/ei/current`, the `ei` role's, decides a read of the whole domain
      description the newest item names, `{"subjectToken", "keyFingerprint", "environment",
      "application"}` (`Ehos.EiReads.current/2`): 200 as the catalog's, or a refusal as the
      catalog's, 404 `no_document` before the feed has an item, 503 `rendering` while it is
      rendered, or 503 `unavailable` when it cannot be.
    * `POST /internal/v1/ei/read`, the `ei` role's, decides a recipient's read of a page of one
      view's rows or one document view's documents, `{"subjectToken", "keyFingerprint", "kind",
      "environment", "application", "view", "first", "since"}` (`Ehos.EiReads.read/2`): 200 with
      the `recipient` and the grant, the address, system credential and entry the role reads the
      page with, or a refusal as the catalog's, and 404 `not_a_document` for documents of a view
      that is not a document view.

  A request whose token is neither caller's, or another caller's than its route's, or that names
  no route, is answered 401 before any work; a route asked with another method, 404.
  """

  use Plug.Router, copy_opts_to_assign: :internal

  alias Ehos.DataAccess
  alias Ehos.DataAccess.ServiceAccountTokens
  alias Ehos.EiReads
  alias Ehos.SignIn.AssistantExchange
  alias Plug.Router.Utils

  # D-214: each route's caller; the listener answers one only to its own.
  @callers %{
    ["internal", "v1", "tunnels"] => :gateway,
    ["internal", "v1", "checks"] => :gateway,
    ["internal", "v1", "assistants", "exchange"] => :mcp,
    ["internal", "v1", "assistants", "view"] => :mcp,
    ["internal", "v1", "ei", "catalog"] => :ei,
    ["internal", "v1", "ei", "feed"] => :ei,
    ["internal", "v1", "ei", "current"] => :ei,
    ["internal", "v1", "ei", "read"] => :ei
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
        ei_repo: nil,
        ei_account: nil,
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

  post "/internal/v1/ei/catalog" do
    case EiReads.catalog(conn.body_params, ei_on(conn)) do
      {:ok, read} -> json(conn, 200, read)
      {:error, refusal} -> ei_refused(conn, refusal)
    end
  end

  post "/internal/v1/ei/feed" do
    case EiReads.feed(conn.body_params, ei_on(conn)) do
      {:ok, read} -> json(conn, 200, read)
      {:error, refusal} -> ei_refused(conn, refusal)
    end
  end

  post "/internal/v1/ei/current" do
    case EiReads.current(conn.body_params, ei_on(conn)) do
      {:ok, read} -> json(conn, 200, read)
      {:error, refusal} -> ei_refused(conn, refusal)
    end
  end

  post "/internal/v1/ei/read" do
    case EiReads.read(conn.body_params, ei_on(conn)) do
      {:ok, grant} -> json(conn, 200, grant)
      {:error, refusal} -> ei_refused(conn, refusal)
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
      Enum.reject(
        [gateway: opts[:account], mcp: opts[:mcp_account], ei: opts[:ei_account]],
        &is_nil(elem(&1, 1))
      )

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

  defp ei_on(conn), do: [repo: conn.assigns.internal[:ei_repo]]

  # D-EI: the role answers the recipient from these; each message says what occurred and why.
  defp ei_refused(conn, {:rate_limited, seconds}) do
    json(conn, 429, %{
      error: :rate_limited,
      message: "This recipient read too often. Read again in #{seconds} seconds.",
      retryAfter: seconds
    })
  end

  defp ei_refused(conn, :invalid_request),
    do: json(conn, 400, %{error: :invalid_request, message: "The request is not one EHOS reads."})

  defp ei_refused(conn, :invalid_token),
    do:
      json(conn, 401, %{
        error: :invalid_token,
        message:
          "EHOS does not accept this credential: it expired, or its recipient or key was " <>
            "removed. Get a new credential."
      })

  defp ei_refused(conn, :not_exported),
    do:
      json(conn, 404, %{
        error: :not_exported,
        message:
          "EHOS does not export this here: the application has no current deployment in a " <>
            "production environment of this name, its export is paused, or it does not export " <>
            "this view. Read the catalog to see what is exported."
      })

  defp ei_refused(conn, :not_a_document),
    do:
      json(conn, 404, %{
        error: :not_a_document,
        message:
          "This view is not a document view, so EHOS does not read its documents. Read its rows."
      })

  defp ei_refused(conn, :pseudonym_key_changed),
    do:
      json(conn, 409, %{
        error: :pseudonym_key_changed,
        message:
          "The pseudonym key of the ei role is not the one EHOS pinned. An administrator must " <>
            "restore the pinned key, or accept the new one, before the role answers again."
      })

  defp ei_refused(conn, :unknown_item),
    do:
      json(conn, 409, %{
        error: :unknown_item,
        message:
          "The feed has no item of that name. Read /current as on a first load, then read the " <>
            "feed after its item."
      })

  defp ei_refused(conn, :no_document),
    do:
      json(conn, 404, %{
        error: :no_document,
        message: "The feed has no item for this application yet."
      })

  defp ei_refused(conn, :rendering),
    do:
      json(conn, 503, %{
        error: :rendering,
        message: "EHOS is rendering this document now. Try again in a few seconds."
      })

  defp ei_refused(conn, :unavailable),
    do:
      json(conn, 503, %{
        error: :unavailable,
        message: "EHOS could not render this document. Try again later."
      })

  # D-149: when the request arrived, before its token is reviewed: a check applied after a later
  # one releases nothing that one reported (`Ehos.DataAccess.check_tunnels/2`).
  defp received(conn, _opts), do: put_private(conn, :received, DateTime.utc_now())

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end

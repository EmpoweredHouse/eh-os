defmodule Ehos.Ei.Endpoint do
  @moduledoc """
  The `ei` role's HTTP listener: what a recipient reads, at `https://ei.<host>/`, as its API
  description says (`Ehos.Ei.OpenApi`).

    * `GET /openapi.json`: the description, to anyone.
    * `GET /v1/catalog` and `GET /v1/catalog/<environment>/<application>`: what the governance
      plane answers for the recipient whose access token the request carries
      (`Ehos.Ei.Governance`), sent on as it is.
    * `GET /v1/domain/<environment>/<application>/feed?after=&limit=` and `…/current`: the
      application's domain feed and its whole description, likewise. A `limit` other than a
      whole number from 1 to 50, an `after` that is no item's name, or a query string that is not
      valid percent-encoded UTF-8, is 400 `invalid_request` before any token is read.
    * `GET /v1/views/<environment>/<application>/<view>`: a page of the view's rows, which the
      governance plane allows and the role reads from the application (`Ehos.Ei.Views`).
    * `GET /v1/documents/<environment>/<application>/<view>`: a page of a document view's
      documents, likewise, always whole: a `since` is 400 `invalid_since`, and a view that is not
      a document view 404 `not_a_document`.

  Every other path or method is 404 `not_found`, before any token is read. A read needs a bearer
  token in the `authorization` header; the role reads no cookie, no body and no token in the
  query, and sends no CORS header. A request without one is 401 `invalid_token` with
  `WWW-Authenticate: Bearer realm="ehos"`, and a token EHOS refuses is 401 with
  `error="invalid_token"` in that header too (RFC 6750). The role verifies no token itself: once
  the governance plane has named the recipient, the role counts the request against the
  recipient's rate (`Ehos.Ei.Rate`) and the requests it holds open (`Ehos.Ei.InFlight`), each 429
  `rate_limited` with `Retry-After` past its bound. A request is open from the governance plane's
  answer to the last byte of the role's. A refusal is `{"error", "message"}`, and `state` with
  `not_ready`; every answer is `Cache-Control: no-store`.

  Takes `settings:`, `rate:`, the limits of `Ehos.Ei.Rate`, `in_flight:`, the registry of
  `Ehos.Ei.InFlight`, and `checks:`, the limits of the check of a page (`Ehos.Ei.ViewPage`).
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias Attesto.Plug.Authenticate

  alias Ehos.Ei.{
    Governance,
    InFlight,
    Keys,
    OpenApi,
    Pseudonyms,
    Rate,
    Router,
    Settings,
    ViewPage,
    Views
  }

  @max_token 8_192

  @messages %{
    not_found: "The ei role has no such path. Read its description at /openapi.json.",
    no_token:
      "This request has no access token. Get one at the token endpoint, and send it as a bearer token.",
    invalid_token:
      "The access token is expired or not valid here. Get a new one at the token endpoint.",
    not_exported:
      "No production environment or application of that name is exported, or its export is " <>
        "paused. Read the catalog again.",
    governance_rate:
      "EHOS allows this recipient no more reads now. Wait for the seconds that Retry-After gives.",
    busy:
      "This recipient has #{InFlight.limit()} requests open on this server. Wait for one to end.",
    unavailable: "EHOS cannot decide the read now. Try again later.",
    no_such_application:
      "No production environment or application of that name. Read the catalog again.",
    unknown_item:
      "The feed has no item of that name. Read /current as on a first load, then read the feed " <>
        "after its item.",
    no_document: "The feed has no item for this application yet.",
    rendering: "EHOS is rendering this document now. Try again in a few seconds.",
    invalid_limit: "The limit must be a whole number from 1 to 50.",
    invalid_after:
      "The after parameter must be the name of an item the feed gave: " <>
        "<environment>/<application>/<deployment id>.",
    view_not_exported:
      "No production environment, application or view of that name is exported, or its export " <>
        "is paused. Read the catalog again.",
    invalid_view_limit: "The limit must be a whole number from 1 to 1000.",
    invalid_request:
      "The role cannot read this query string, because it is not valid percent-encoded UTF-8. " <>
        "Encode its parameters again.",
    invalid_since:
      "since must be an RFC 3339 instant of at most 64 bytes, sent on a first page only, " <>
        "without a cursor.",
    documents_whole: "A document view is always read whole. Send no since.",
    not_a_document: "This view is not a document view. Read its rows at /v1/views.",
    invalid_cursor:
      "This cursor is not valid for this read. Start the read again from its first page.",
    unknown_since:
      "The application cannot say what changed since this date. Read the view whole, without since.",
    format_changed:
      "The view's format changed since this read began. Read the catalog and start the view again.",
    page_too_large:
      "The page is larger than the role sends. Send the same request with a smaller limit.",
    invalid_value:
      "The application sent a page that its export does not allow, so the role withheld it. " <>
        "Try again later; EHOS has logged it.",
    application_refused: "The application refused the read. Try again later.",
    application_unavailable: "The application did not answer. Try again later."
  }

  @not_ready %{
    "rebuilding" => "The application is rebuilding this view. Try again later.",
    "stale" => "The application has not applied all of its events to this view. Try again later.",
    "failing" => "The application cannot apply its events to this view now. Try again later.",
    "forgetting" => "The application is erasing personal data from this view. Try again later.",
    "busy" =>
      "The application is writing this view now. Send the same request again in a few seconds."
  }

  @statuses %{
    invalid_request: 400,
    invalid_view_limit: 400,
    invalid_since: 400,
    invalid_cursor: 400,
    unknown_since: 409,
    format_changed: 409,
    page_too_large: 413,
    invalid_value: 502,
    application_refused: 502,
    application_unavailable: 503,
    unavailable: 503
  }

  # The role's `ItemName`: an environment's name, an application's, and a deployment's id.
  @item ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\/[a-z]([-a-z0-9]{0,61}[a-z0-9])?\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/
  @max_item 160
  @default_limit 10

  @impl true
  def init(opts) do
    %{
      settings: %Settings{} = Keyword.fetch!(opts, :settings),
      rate: Keyword.fetch!(opts, :rate),
      in_flight: Keyword.fetch!(opts, :in_flight),
      checks: Keyword.get(opts, :checks, ViewPage.limits())
    }
  end

  @impl true
  def call(conn, state) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> answer(Router.route(conn.method, conn.path_info), state)
  end

  @doc "The message a refusal `code` carries, for a person who reads it."
  @spec message(atom() | {:not_ready, String.t()}) :: String.t()
  def message({:not_ready, state}), do: Map.fetch!(@not_ready, state)
  def message(code), do: Map.fetch!(@messages, code)

  defp answer(conn, :none, _state), do: refuse(conn, 404, "not_found", message(:not_found))
  defp answer(conn, :openapi, _state), do: json(conn, 200, OpenApi.document())

  defp answer(conn, {:catalog, _scope} = route, state),
    do: conn |> bearer() |> read(conn, state, route)

  defp answer(conn, {:current, _scope} = route, state),
    do: conn |> bearer() |> read(conn, state, route)

  defp answer(conn, {kind, names}, state) when kind in [:views, :documents],
    do: conn |> bearer() |> view(conn, state, {read_kind(kind), names})

  defp answer(conn, {:feed, scope}, state) do
    with {:ok, conn} <- query(conn),
         {:ok, after_item} <- after_item(conn.query_params["after"]),
         {:ok, limit} <- limit(conn.query_params["limit"]) do
      conn |> bearer() |> read(conn, state, {:feed, scope, after_item, limit})
    else
      {:error, %Plug.Conn{} = conn} ->
        refuse(conn, 400, "invalid_request", message(:invalid_request))

      {:error, code} ->
        refuse(conn, 400, "invalid_request", message(code))
    end
  end

  defp after_item(nil), do: {:ok, nil}

  defp after_item(item) when is_binary(item) and byte_size(item) <= @max_item do
    if Regex.match?(@item, item), do: {:ok, item}, else: {:error, :invalid_after}
  end

  defp after_item(_item), do: {:error, :invalid_after}

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {limit, ""} when limit in 1..50 -> {:ok, limit}
      _other -> {:error, :invalid_limit}
    end
  end

  defp limit(_limit), do: {:error, :invalid_limit}

  defp read(:none, conn, _state, _route), do: unauthorized(conn, :none)
  defp read(:invalid, conn, _state, _route), do: unauthorized(conn, :invalid)

  defp read({:ok, token}, conn, state, route) do
    fingerprint = Pseudonyms.fingerprint(Keys.current().pseudonym())

    route
    |> called(state.settings, token, fingerprint)
    |> domain_refusal(route)
    |> decided(conn, state)
  end

  defp called({:catalog, scope}, settings, token, fingerprint),
    do: Governance.current().catalog(settings, token, fingerprint, scope)

  defp called({:feed, scope, after_item, limit}, settings, token, fingerprint),
    do: Governance.current().feed(settings, token, fingerprint, scope, after_item, limit)

  defp called({:current, scope}, settings, token, fingerprint),
    do: Governance.current().current(settings, token, fingerprint, scope)

  # The domain description does not depend on the export: its `not_exported` says only that no
  # such application is in force in such an environment.
  defp domain_refusal({:error, :not_exported}, {:catalog, _scope}), do: {:error, :not_exported}
  defp domain_refusal({:error, :not_exported}, _domain), do: {:error, :no_such_application}
  defp domain_refusal(decided, _route), do: decided

  defp decided({:ok, recipient, answer}, conn, state),
    do: counted(conn, state, recipient, fn -> sent(conn, answer) end)

  defp decided({:error, :invalid_token}, conn, _state), do: unauthorized(conn, :invalid)

  defp decided({:error, :not_exported}, conn, _state),
    do: refuse(conn, 404, "not_exported", message(:not_exported))

  defp decided({:error, :no_such_application}, conn, _state),
    do: refuse(conn, 404, "not_exported", message(:no_such_application))

  defp decided({:error, :unknown_item}, conn, _state),
    do: refuse(conn, 409, "unknown_item", message(:unknown_item))

  defp decided({:error, :no_document}, conn, _state),
    do: refuse(conn, 404, "no_document", message(:no_document))

  defp decided({:error, :rendering}, conn, _state),
    do: refuse(conn, 503, "rendering", message(:rendering))

  defp decided({:error, {:rate_limited, seconds}}, conn, _state),
    do: rate_limited(conn, seconds, message(:governance_rate))

  defp decided({:error, :pseudonym_key_changed}, conn, _state) do
    Logger.error(
      "the governance plane refuses every read of the ei role: the role's pseudonym key is not " <>
        "the one EHOS pinned. An administrator must restore the pinned key, or accept the new one."
    )

    unavailable(conn)
  end

  defp decided({:error, :invalid_request}, conn, _state) do
    Logger.error("the governance plane refused a call of the ei role as malformed")
    unavailable(conn)
  end

  defp decided({:error, :unavailable}, conn, _state), do: unavailable(conn)

  defp read_kind(:views), do: :rows
  defp read_kind(:documents), do: :documents

  defp view(:none, conn, _state, _read), do: unauthorized(conn, :none)
  defp view(:invalid, conn, _state, _read), do: unauthorized(conn, :invalid)

  defp view({:ok, token}, conn, state, read) do
    keys = %{pseudonym: Keys.current().pseudonym(), cursor: Keys.current().cursor()}

    conn
    |> query()
    |> requested(read, keys)
    |> asked(token, keys, state)
  end

  # A query string Plug cannot read is a parameter the route does not take.
  defp query(conn) do
    {:ok, fetch_query_params(conn)}
  rescue
    _malformed in Plug.Conn.InvalidQueryError -> {:error, conn}
  end

  defp requested({:ok, conn}, {kind, names}, keys),
    do: {conn, Views.request(kind, names, conn.query_params, keys.cursor)}

  defp requested({:error, conn}, _read, _keys), do: {conn, {:error, :invalid_request}}

  defp asked({conn, {:ok, request}}, token, keys, state) do
    fingerprint = Pseudonyms.fingerprint(keys.pseudonym)

    state.settings
    |> Governance.current().read(token, fingerprint, Views.asked(request))
    |> granted(conn, state, request, keys)
  end

  defp asked({conn, {:error, refusal}}, _token, _keys, _state), do: refused(conn, refusal)

  defp granted({:ok, grant}, conn, state, request, keys) do
    counted(conn, state, grant.recipient, fn ->
      request |> Views.read(grant, keys, state.checks) |> viewed(conn)
    end)
  end

  defp granted({:error, :not_exported}, conn, _state, _request, _keys),
    do: refuse(conn, 404, "not_exported", message(:view_not_exported))

  defp granted({:error, :not_a_document}, conn, _state, _request, _keys),
    do: refuse(conn, 404, "not_a_document", message(:not_a_document))

  defp granted(refusal, conn, state, _request, _keys), do: decided(refusal, conn, state)

  defp viewed({:ok, body}, conn), do: json(conn, 200, body)
  defp viewed({:error, refusal}, conn), do: refused(conn, refusal)

  # Counts the request against the recipient's rate, and holds it open, as one of the recipient's,
  # until `answer` has sent its last byte.
  defp counted(conn, state, recipient, answer) do
    case Rate.hit(state.rate, recipient.id) do
      :ok -> state.in_flight |> InFlight.hold(recipient.id, answer) |> held(conn)
      {:retry_after, seconds} -> rate_limited(conn, seconds, too_many(state.rate))
    end
  end

  defp refused(conn, {:not_ready, state} = code) do
    json(conn, 503, Jason.encode!(%{error: "not_ready", message: message(code), state: state}))
  end

  # A view's limit is refused as the API describes it, with a message of its own.
  defp refused(conn, :invalid_view_limit),
    do: refuse(conn, 400, "invalid_request", message(:invalid_view_limit))

  # A document view is read whole: its `since` is refused as the API describes it.
  defp refused(conn, :documents_whole),
    do: refuse(conn, 400, "invalid_since", message(:documents_whole))

  defp refused(conn, code),
    do: refuse(conn, Map.fetch!(@statuses, code), Atom.to_string(code), message(code))

  defp held(:busy, conn), do: rate_limited(conn, 1, message(:busy))
  defp held(%Plug.Conn{} = sent, _conn), do: sent

  defp sent(conn, answer) do
    body = Jason.encode!(answer)

    if byte_size(body) > Ehos.Ei.max_answer_bytes() do
      Logger.error("the governance plane answered the ei role more than it may send on")
      unavailable(conn)
    else
      json(conn, 200, body)
    end
  end

  defp unauthorized(conn, :none) do
    conn
    |> put_resp_header("www-authenticate", ~s(Bearer realm="ehos"))
    |> refuse(401, "invalid_token", message(:no_token))
  end

  defp unauthorized(conn, :invalid) do
    conn
    |> put_resp_header("www-authenticate", ~s(Bearer realm="ehos", error="invalid_token"))
    |> refuse(401, "invalid_token", message(:invalid_token))
  end

  defp rate_limited(conn, seconds, message) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> refuse(429, "rate_limited", message)
  end

  defp too_many(rate) do
    "This recipient sent more than #{Keyword.fetch!(rate, :requests)} requests in 1 minute. " <>
      "Wait for the seconds that Retry-After gives."
  end

  defp unavailable(conn), do: refuse(conn, 503, "unavailable", message(:unavailable))

  defp refuse(conn, status, code, message),
    do: json(conn, status, Jason.encode!(%{error: code, message: message}))

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, body)
    |> halt()
  end

  # One `authorization` header with a bearer token, read with attesto's parser as the `mcp` role
  # reads it. A header of another scheme is no credential; a bearer one that is empty, repeated
  # or longer than any token EHOS issues is a credential refused.
  defp bearer(conn) do
    conn |> get_req_header("authorization") |> bearer_token()
  end

  defp bearer_token([]), do: :none

  defp bearer_token([value]) do
    case Authenticate.parse_authorization(value) do
      {:ok, :bearer, token} when byte_size(token) <= @max_token -> {:ok, token}
      {:ok, :bearer, _too_long} -> :invalid
      _other -> scheme(value)
    end
  end

  defp bearer_token(_several), do: :invalid

  defp scheme(value) do
    if value |> String.downcase() |> String.starts_with?("bearer"), do: :invalid, else: :none
  end
end

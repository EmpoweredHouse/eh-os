defmodule Ehos.Ei.Views do
  @moduledoc """
  A read through the `ei` role of a view's rows, `GET /v1/views/<environment>/<application>/<view>`
  with `since`, `cursor` and `limit`, or of a document view's documents,
  `GET /v1/documents/<environment>/<application>/<view>` with `cursor` and `limit`:

    * `request/4` reads the parameters, and unseals the cursor (`Ehos.Ei.Cursor`);
    * `asked/1` is what the role asks the governance plane (`Ehos.Ei.Governance`), which decides
      the read, records it and issues a system credential for it;
    * `read/4` checks that a cursor continues the read the governance plane allowed, calls the
      application's export query with the credential (`Ehos.Ei.Applications`), takes the
      application's refusals as the role's, checks and pseudonymises the page
      (`Ehos.Ei.ViewPage`, `Ehos.Ei.DocumentPage`), seals its `next`, and answers it, at most the
      role's answer bound.

  `since` goes to the application byte for byte, on the first page of rows only: a document view
  is read whole. A page the role withholds is logged with the read's record and the credential's
  `jti`, never with a value of the page.
  """

  require Logger

  alias Ehos.Ei.{Applications, Cursor, DocumentPage, Governance, ViewPage}

  @default_limit 500
  @max_limit 1_000
  @max_since 64
  @states ~w(rebuilding stale failing forgetting busy)

  @typedoc "The environment's, the application's and the view's names, as the path gives them."
  @type names :: {String.t(), String.t(), String.t()}

  @typedoc "What a read reads: a view's rows, or a document view's documents."
  @type kind :: :rows | :documents

  @typedoc "A request's parameters, read."
  @type request :: %{
          kind: kind(),
          environment: String.t(),
          application: String.t(),
          view: String.t(),
          limit: pos_integer(),
          since: String.t() | nil,
          cursor: Cursor.t() | nil
        }

  @typedoc "The two keys of the role (`Ehos.Ei.Keys`)."
  @type keys :: %{pseudonym: binary(), cursor: binary()}

  @typedoc """
  Why the role answers no page, each a refusal of the role's API description: `{:not_ready,
  state}` with the application's state.
  """
  @type refusal ::
          :invalid_view_limit
          | :invalid_since
          | :documents_whole
          | :invalid_cursor
          | :unknown_since
          | :format_changed
          | :page_too_large
          | :invalid_value
          | :application_refused
          | {:not_ready, String.t()}
          | :application_unavailable
          | :unavailable

  @doc """
  The request `params`, a query string's, to read `kind` of the view `names` names, with the cursor
  unsealed under `cursor_key`: `limit` is a whole number from 1 to #{@max_limit}
  (#{@default_limit} when none, else `:invalid_view_limit`); `since` an RFC 3339 instant of at most
  #{@max_since} bytes, sent without a cursor (else `:invalid_since`), and none for documents (else
  `:documents_whole`); and `cursor` one the role sealed in the last 24 hours (else
  `:invalid_cursor`).
  """
  @spec request(kind(), names(), map(), binary()) ::
          {:ok, request()}
          | {:error, :invalid_view_limit | :invalid_since | :documents_whole | :invalid_cursor}
  def request(kind, {environment, application, view}, params, cursor_key)
      when kind in [:rows, :documents] do
    with {:ok, limit} <- limit(params["limit"]),
         {:ok, since} <- since(kind, params["since"], params["cursor"]),
         {:ok, cursor} <- cursor(params["cursor"], cursor_key) do
      {:ok,
       %{
         kind: kind,
         environment: environment,
         application: application,
         view: view,
         limit: limit,
         since: since,
         cursor: cursor
       }}
    end
  end

  @doc "What the role asks the governance plane for `request`."
  @spec asked(request()) :: Governance.read_request()
  def asked(request) do
    %{
      kind: request.kind,
      environment: request.environment,
      application: request.application,
      view: request.view,
      first: is_nil(request.cursor),
      since: request.since
    }
  end

  @doc """
  The page `request` reads, as the role answers it, once the governance plane allowed the read
  as `grant`: a JSON object of at most the role's answer bound, checked within `limits`
  (`Ehos.Ei.ViewPage.limits/0`), of rows or of documents as `request` reads; or why the role
  answers no page.
  """
  @spec read(request(), Governance.grant(), keys(), ViewPage.limits()) ::
          {:ok, binary()} | {:error, refusal()}
  def read(request, grant, keys, limits) do
    read = read_of(request, grant, keys.pseudonym)

    with :ok <- continued(request, grant),
         {:ok, entry} <- entry(request, grant),
         {:ok, answer} <- exported(request, grant),
         {:ok, page} <- checked(entry, read, answer, limits, request, grant),
         {:ok, next} <- next(page, read, request, grant, keys.cursor) do
      answered(page, next, grant, request)
    end
  end

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(text) when is_binary(text) do
    case Integer.parse(text) do
      {limit, ""} when limit in 1..@max_limit and byte_size(text) <= 4 -> {:ok, limit}
      _other -> {:error, :invalid_view_limit}
    end
  end

  defp limit(_list_or_map), do: {:error, :invalid_view_limit}

  defp since(_kind, nil, _cursor), do: {:ok, nil}
  defp since(:documents, _text, _cursor), do: {:error, :documents_whole}

  defp since(:rows, text, nil) when is_binary(text) and byte_size(text) <= @max_since do
    case DateTime.from_iso8601(text) do
      {:ok, _at, _offset} -> {:ok, text}
      _not_an_instant -> {:error, :invalid_since}
    end
  end

  defp since(:rows, _text, _cursor), do: {:error, :invalid_since}

  defp cursor(nil, _key), do: {:ok, nil}

  defp cursor(text, key) do
    case Cursor.unseal(key, text) do
      {:ok, cursor} -> {:ok, cursor}
      :invalid -> {:error, :invalid_cursor}
    end
  end

  defp read_of(request, grant, master) do
    cursor = request.cursor

    %{
      first: is_nil(cursor),
      changes: if(cursor, do: cursor.changes, else: not is_nil(request.since)),
      read_at: cursor && cursor.read_at,
      environment: request.environment,
      application: request.application,
      recipient: grant.recipient.id,
      generation: grant.generation,
      master: master
    }
  end

  # A cursor continues one read: of this recipient and generation, of this view, of rows or of
  # documents as this request, and of the view's format in force.
  defp continued(%{cursor: nil}, _grant), do: :ok

  defp continued(%{cursor: cursor} = request, grant) do
    cond do
      {cursor.recipient, cursor.generation, cursor.environment, cursor.application, cursor.view,
       cursor.kind} !=
          {grant.recipient.id, grant.generation, request.environment, request.application,
           request.view, Atom.to_string(request.kind)} ->
        {:error, :invalid_cursor}

      cursor.format != grant.format ->
        {:error, :format_changed}

      true ->
        :ok
    end
  end

  defp entry(request, grant) do
    case built(request.kind, grant) do
      {:ok, entry} ->
        {:ok, entry}

      {:error, why} ->
        Logger.error(
          "the ei role cannot read the view #{where(request)} with the entry the governance " <>
            "plane gave: #{why} (read #{grant.read}, credential #{grant.jti})"
        )

        {:error, :unavailable}
    end
  end

  defp built(:rows, grant), do: ViewPage.entry(grant.entry, grant.dropped, grant.format)

  defp built(:documents, grant),
    do: DocumentPage.entry(grant.entry, grant.dropped, grant.format, grant.titles)

  defp exported(request, grant) do
    grant.address
    |> Applications.current().export(pairs(request), grant.credential)
    |> refused()
  end

  defp pairs(request) do
    [
      {"view", request.view},
      {"kind", Atom.to_string(request.kind)},
      {"limit", Integer.to_string(request.limit)}
    ] ++
      if(request.since, do: [{"since", request.since}], else: []) ++
      if request.cursor, do: [{"cursor", request.cursor.cursor}], else: []
  end

  defp refused({:ok, 200, page}), do: {:ok, page}

  defp refused({:ok, 503, %{"error" => "not_ready", "state" => state}}) when state in @states,
    do: {:error, {:not_ready, state}}

  defp refused({:ok, 409, %{"error" => "unknown_since"}}), do: {:error, :unknown_since}
  defp refused({:ok, 409, %{"error" => "format_changed"}}), do: {:error, :format_changed}
  defp refused({:ok, 400, %{"error" => "invalid_since"}}), do: {:error, :invalid_since}
  defp refused({:ok, 400, %{"error" => "invalid_cursor"}}), do: {:error, :invalid_cursor}
  defp refused({:ok, status, _body}) when status in 400..499, do: {:error, :application_refused}
  defp refused({:ok, _status, _body}), do: {:error, :application_unavailable}
  defp refused({:error, :too_large}), do: {:error, :page_too_large}
  defp refused({:error, :unavailable}), do: {:error, :application_unavailable}

  defp checked(entry, read, answer, limits, request, grant) do
    case page(request.kind, entry, read, answer, limits) do
      {:ok, page} ->
        {:ok, page}

      {:error, {:invalid_value, why}} ->
        withheld(request, grant, why)

      {:error, :too_long} ->
        Logger.error(
          "the ei role took longer than its limits to check a page of the view " <>
            "#{where(request)} (read #{grant.read}, credential #{grant.jti})"
        )

        {:error, :page_too_large}

      {:error, :too_large} ->
        too_large(request, grant)

      {:error, refusal} ->
        {:error, refusal}
    end
  end

  defp page(:rows, entry, read, answer, limits), do: ViewPage.page(entry, read, answer, limits)

  defp page(:documents, entry, read, answer, limits),
    do: DocumentPage.page(entry, read, answer, limits)

  defp next(%{next: nil}, _read, _request, _grant, _key), do: {:ok, nil}

  defp next(page, read, request, grant, key) do
    cursor = %{
      recipient: grant.recipient.id,
      generation: grant.generation,
      environment: request.environment,
      application: request.application,
      view: request.view,
      kind: Atom.to_string(request.kind),
      format: grant.format,
      read_at: Map.get(page, :read_at),
      changes: read.changes,
      cursor: page.next
    }

    case Cursor.seal(key, cursor) do
      {:ok, sealed} -> {:ok, sealed}
      :too_long -> withheld(request, grant, "the application's cursor is too long to carry")
    end
  end

  defp answered(page, next, grant, request) do
    body = request.kind |> body(page, next, grant) |> Jason.encode!()

    if byte_size(body) <= Ehos.Ei.max_answer_bytes(),
      do: {:ok, body},
      else: too_large(request, grant)
  end

  defp too_large(request, grant) do
    Logger.warning(
      "a page of the view #{where(request)} is larger than the ei role sends, with the " <>
        "pseudonyms and units it adds (read #{grant.read})"
    )

    {:error, :page_too_large}
  end

  defp body(:rows, page, next, grant),
    do: %{
      format: grant.format,
      readAt: page.read_at,
      rows: page.rows,
      removed: page.removed,
      next: next
    }

  defp body(:documents, page, next, grant),
    do: %{format: grant.format, documents: page.documents, next: next}

  defp withheld(request, grant, why) do
    Logger.error(
      "the ei role withheld a page of the view #{where(request)}: #{why} " <>
        "(read #{grant.read}, credential #{grant.jti})"
    )

    {:error, :invalid_value}
  end

  defp where(request), do: "#{request.environment}/#{request.application}/#{request.view}"
end

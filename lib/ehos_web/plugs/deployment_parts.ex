defmodule EhosWeb.Plugs.DeploymentParts do
  @moduledoc """
  Reads a deployment's `multipart/form-data` body, the manifest with the application's graph
  documents (D-123), which `EhosWeb.Plugs.RawBody` set aside unread. It runs in
  `EhosWeb.DeploymentController`, after the router's pipeline has authenticated the caller and the
  controller has asked whether they may deploy anywhere that reaches the environment
  (`Ehos.Deployments.deploys_there/3`), so nobody without a credential, or without the right
  to deploy there, makes EHOS read the parts.

  With `leading:`, a list of `{name, limit}`, the body starts with those parts, in that order, each
  kept by name in `conn.private[:ehos_leading_parts]`: a build's `build` and `bundle`.
  Then a part is named `manifest`, its bytes as they are, kept as `conn.private[:ehos_raw_body]`
  as a body of `application/json` is; each part after it is named `graph`, one graph document,
  kept in order as `conn.private[:ehos_graph_documents]`. Each is read under a limit of its own, and
  the documents under `:total` in all, a chunk of `@read_length` at a time, so at most two
  chunks past either are held. Parts stop being read
  once there is one
  document more than `:most`, which `Ehos.Deployments.deploy/5` then refuses, recorded; with
  `documents: false`, as for a preview, which decodes none, each is read under the same limits
  and not kept, so the parts after them are read as a deployment's are.

  With `trailing:`, a list of `{name, limit}`, parts of those names may follow the documents, each
  at most once, in that order, any of them left out, and nothing after the last: a deployment's
  `assistant` (D-214), and a build's `assistant` and `openapi` (D-175). Each is kept by name in
  `conn.private[:ehos_trailing_parts]`, which holds none the body did not.

      plug EhosWeb.Plugs.DeploymentParts,
        manifest: 1_048_576, document: 1_048_576, total: 33_554_432, most: 512

  Answered here, and not recorded, as a body past its length or a missing parameter is not: 413 for
  a part past its limit, documents past theirs in all, or headers past theirs; 422 for a first
  part that is not the manifest, a second manifest, a part of another name, a part's header or
  boundary line Plug cannot read, or a body that ends before its last part does. Each
  such answer closes the connection, so the server reads nothing more of the body to keep it; so
  does any answer to a body not read to its end (`EhosWeb.Plugs.RawBody`), which is marked here
  as `conn.private[:ehos_multipart_read]` when it was.
  """

  @behaviour Plug

  alias EhosWeb.APIRefusal
  alias Plug.Conn
  alias Plug.Conn.Utils

  # A part's headers are a disposition and perhaps a type: far less than Plug's 64 KB.
  @headers_length 8_192
  @max_headers 10
  @header_rule "each header a name and a value on one line, no space in a name, " <>
                 "and nothing after a boundary on its line."
  # How much is read at a time: Plug passes its `:length` to the adapter as the most one read
  # returns, and checks it only between reads, so a part is read in chunks this long and counted.
  @read_length 65_536

  @impl true
  def init(opts),
    do:
      opts
      |> Keyword.put_new(:documents, true)
      |> Keyword.put_new(:leading, [])
      |> Keyword.put_new(:body, "deployment")
      |> Keyword.put_new(:trailing, [])
      |> Map.new()

  @impl true
  def call(%Conn{private: %{ehos_multipart: type}} = conn, opts) do
    # What the body is a deployment's or a build's, for a refusal that reads no option.
    conn =
      conn
      |> Conn.put_req_header("content-type", type)
      |> Conn.put_private(:ehos_parts_of, opts.body)

    result =
      with {:ok, leading, conn} <- leading(conn, opts, opts.leading, %{}),
           {:ok, manifest, conn} <- first(conn, opts),
           {:ok, graph, trailing, conn} <- documents(conn, opts, []) do
        {:ok, leading, manifest, graph, trailing, conn}
      end

    case result do
      {:ok, leading, manifest, graph, trailing, conn} ->
        conn
        |> Conn.put_private(:ehos_leading_parts, leading)
        |> Conn.put_private(:ehos_raw_body, manifest)
        |> Conn.put_private(:ehos_graph_documents, graph)
        |> Conn.put_private(:ehos_trailing_parts, trailing)
        |> Conn.delete_req_header("content-type")

      {:error, conn, status, code, message} ->
        conn
        |> Conn.put_resp_header("connection", "close")
        |> APIRefusal.refuse(status, code, message)
        |> Conn.halt()
    end
  end

  def call(conn, _opts), do: conn

  # D-146: a build's body names the build and its bundle's index before its manifest, each part in
  # its place and under its own limit.
  defp leading(conn, _opts, [], read), do: {:ok, read, conn}

  defp leading(conn, opts, [{name, limit} | rest], read) do
    case headers(conn) do
      {:ok, ^name, conn} ->
        leading_part(conn, opts, {name, limit}, rest, read)

      {:ok, _name, conn} ->
        invalid(conn, "A #{opts.body}'s body holds the part #{name} there, and another came.")

      {:done, conn} ->
        invalid(conn, "A #{opts.body}'s body holds the part #{name}, and ends before it.")

      error ->
        error
    end
  end

  defp leading_part(conn, opts, {name, limit}, rest, read) do
    with {:ok, bytes, conn} <-
           body(conn, [{limit, "The part #{name} is larger than #{limit} bytes."}]) do
      leading(conn, opts, rest, Map.put(read, name, bytes))
    end
  end

  defp first(conn, opts) do
    case headers(conn) do
      {:ok, "manifest", conn} ->
        body(conn, [{opts.manifest, "The manifest is larger than #{opts.manifest} bytes."}])

      {:ok, _name, conn} ->
        invalid(conn, manifest_expected(opts))

      {:done, conn} ->
        invalid(conn, "A #{opts.body}'s body holds its manifest, and holds no part.")

      error ->
        error
    end
  end

  defp documents(conn, opts, []), do: documents(conn, opts, [], 0, 0)

  # The documents read so far are counted, and their bytes summed, as they are read. A
  # deployment keeps the one past `most` for its refusal; a preview, which keeps none, refuses
  # here, as it does a document past its bytes.
  defp documents(conn, %{documents: false, most: most}, _graph, count, _bytes) when count > most,
    do:
      {:error, conn, :request_entity_too_large, :too_large,
       "The graph documents are more than #{most}."}

  defp documents(conn, %{most: most}, graph, count, _bytes) when count > most,
    do: {:ok, Enum.reverse(graph), %{}, conn}

  defp documents(conn, opts, graph, count, bytes) do
    case headers(conn) do
      {:ok, "graph", conn} ->
        graph_document(conn, opts, graph, count, bytes)

      {:ok, "manifest", conn} ->
        invalid(conn, "A #{opts.body}'s body holds one manifest.")

      {:ok, name, conn} ->
        trailing(conn, opts, name, opts.trailing, %{}, Enum.reverse(graph))

      {:done, conn} ->
        {:ok, Enum.reverse(graph), %{}, Conn.put_private(conn, :ehos_multipart_read, true)}

      error ->
        error
    end
  end

  # D-175, D-214: the parts after the documents, each in its place or left out, and then the
  # body's end. `left` are those that may still come, in their order.
  defp trailing(conn, opts, name, left, read, graph) do
    case Enum.drop_while(left, fn {trailing, _limit} -> trailing != name end) do
      [{^name, limit} | rest] ->
        trailing_part(conn, opts, {name, limit}, rest, read, graph)

      [] when read == %{} ->
        invalid(conn, after_manifest(opts))

      [] ->
        invalid(conn, ends_with(opts, read))
    end
  end

  defp trailing_part(conn, opts, {name, limit}, rest, read, graph) do
    with {:ok, bytes, conn} <-
           body(conn, [{limit, "The part #{name} is larger than #{limit} bytes."}]) do
      after_trailing(conn, opts, rest, Map.put(read, name, bytes), graph)
    end
  end

  defp after_trailing(conn, opts, left, read, graph) do
    case headers(conn) do
      {:done, conn} -> {:ok, graph, read, Conn.put_private(conn, :ehos_multipart_read, true)}
      {:ok, name, conn} -> trailing(conn, opts, name, left, read, graph)
      error -> error
    end
  end

  defp ends_with(opts, read) do
    names = for {name, _limit} <- opts.trailing, is_map_key(read, name), do: name
    "A #{opts.body}'s body ends with its part #{List.last(names)}."
  end

  defp after_manifest(%{trailing: []} = opts),
    do: "After its manifest, a #{opts.body}'s body holds parts named graph alone."

  defp after_manifest(opts),
    do:
      "After its manifest, a #{opts.body}'s body holds parts named graph, then at most one " <>
        "#{Enum.map_join(opts.trailing, ", then at most one ", &elem(&1, 0))}."

  defp graph_document(conn, opts, graph, count, bytes) do
    # D-134: what the documents read so far take counts against what they may be in all.
    limits = [
      {opts.document, "A graph document is larger than #{opts.document} bytes."},
      {opts.total - bytes, "The graph documents are larger than #{opts.total} bytes in all."}
    ]

    with {:ok, document, conn} <- body(conn, limits) do
      documents(conn, opts, kept(opts, document, graph), count + 1, bytes + byte_size(document))
    end
  end

  # A preview decodes no graph document: it reads past each, under the same limits, to the
  # assistant document a deployment would read after them.
  defp kept(%{documents: false}, _document, graph), do: graph
  defp kept(_opts, document, graph), do: [document | graph]

  defp headers(conn) do
    case reading(
           conn,
           &Conn.read_part_headers(&1, length: @headers_length, max_headers: @max_headers)
         ) do
      {:ok, headers, conn} ->
        {:ok, name(headers), conn}

      {:done, conn} ->
        {:done, conn}

      {:error, :too_large, conn} ->
        {:error, conn, :request_entity_too_large, :too_large,
         "A part's headers are larger than #{@headers_length} bytes, " <>
           "or there are more than #{@max_headers} of them."}

      error ->
        error
    end
  end

  # `limits` are each a length the part may not pass, with what is answered when it does.
  defp body(conn, limits, read \\ []) do
    case reading(conn, &Conn.read_part_body(&1, length: @read_length, read_length: @read_length)) do
      {:error, _conn, _status, _code, _message} = error ->
        error

      {more_or_ok, chunk, conn} ->
        limited(conn, limits, [read | chunk], more_or_ok)
    end
  end

  defp limited(conn, limits, read, more_or_ok) do
    case passed(limits, IO.iodata_length(read)) do
      {_limit, message} ->
        {:error, conn, :request_entity_too_large, :too_large, message}

      nil when more_or_ok == :more ->
        body(conn, limits, read)

      nil ->
        {:ok, IO.iodata_to_binary(read), conn}
    end
  end

  defp passed(limits, length), do: Enum.find(limits, fn {limit, _message} -> length > limit end)

  # Plug raises when the body ends before its closing boundary, when a part's header holds a line
  # break or a name a space, and when a boundary has more on its line.
  defp reading(conn, read) do
    read.(conn)
  rescue
    error in RuntimeError ->
      if error.message =~ "body terminated too soon",
        do:
          invalid(
            conn,
            "A #{conn.private[:ehos_parts_of]}'s body ends before its last part does."
          ),
        else: reraise(error, __STACKTRACE__)

    # Named apart from ErlangError, which also rescues them, so the compiler sees their clauses.
    error in [ErlangError, CaseClauseError, FunctionClauseError] ->
      if header_error?(error, __STACKTRACE__),
        do: invalid(conn, "A part's header is not valid: #{@header_rule}"),
        else: reraise(error, __STACKTRACE__)
  end

  defp header_error?(%ErlangError{original: original}, _stacktrace),
    do: original in [:invalid_header_name, :invalid_header_value]

  defp header_error?(%error{}, [{:plug_multipart, _function, _arity, _at} | _rest])
       when error in [CaseClauseError, FunctionClauseError],
       do: true

  defp header_error?(_error, _stacktrace), do: false

  # The name a part's `content-disposition: form-data; name="…"` gives it, if any.
  defp name(headers) do
    with {_, disposition} <- List.keyfind(headers, "content-disposition", 0),
         [kind | params] <- String.split(disposition, ";", parts: 2),
         "form-data" <- kind |> String.trim() |> String.downcase() do
      params |> List.first("") |> Utils.params() |> Map.get("name")
    else
      _other -> nil
    end
  end

  defp manifest_expected(%{leading: []} = opts),
    do: "The first part of a #{opts.body}'s body is its manifest."

  defp manifest_expected(%{leading: leading} = opts),
    do:
      "After #{Enum.map_join(leading, " and ", &elem(&1, 0))}, a #{opts.body}'s body holds " <>
        "its manifest."

  defp invalid(conn, message), do: {:error, conn, :unprocessable_entity, :invalid, message}
end

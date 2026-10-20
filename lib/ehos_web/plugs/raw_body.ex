defmodule EhosWeb.Plugs.RawBody do
  @moduledoc """
  Reads the body of the requests that take a document as it was sent, before `Plug.Parsers`
  decodes it, and keeps it in `conn.private[:ehos_raw_body]`.

  A manifest is validated from its bytes (D-38), and a body that is not JSON must reach
  `Ehos.Applications.submit_manifest/2` to be refused and recorded, not be turned into a 400 by
  the parser. The request's content type is removed once its body is read, so `Plug.Parsers`
  decodes nothing: a multipart parser, given the body that is left, would answer 400.

      plug EhosWeb.Plugs.RawBody,
        paths: [["api", "v1", "applications", "manifests"]],
        length: 1_048_576,
        documents: [paths: [["api", "v1", "deployments"]], length: 1_048_576, most: 16]

  A body longer than `length` is answered 413 here, before the parsers would read the rest of it,
  and the request goes no further.

  On a path of `documents`, a body of `multipart/form-data` is a manifest with the graph documents
  of a deployment (D-123, #785): a part named `manifest`, kept as `:ehos_raw_body`, and a part
  named `graph` for each document, kept in order as `:ehos_graph_documents`. Each part is read
  with `Plug.Conn.read_part_body/2` under a limit of its own, the manifest's `length` and a
  document's `documents[:length]`, and a part past it is answered 413. Parts stop being read once
  there is one document more than `documents[:most]`, which the deployment then refuses as too
  many. A body without exactly one `manifest` part, or with a part of another name, is answered
  422. Neither answer is recorded, as a body past its length is not.
  """

  @behaviour Plug

  alias Plug.Conn.Utils

  # A part's headers are a disposition and perhaps a type: far less than Plug's 64 KB.
  @headers_length 8_192

  @impl true
  def init(opts) do
    documents = Keyword.get(opts, :documents, paths: [])

    opts
    |> Keyword.take([:paths, :length])
    |> Map.new()
    |> Map.put(:documents, Map.new(documents))
  end

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: path} = conn, %{paths: paths} = opts) do
    cond do
      path in opts.documents.paths and multipart?(conn) -> read_parts(conn, opts)
      path in paths -> read(conn, opts.length)
      true -> conn
    end
  end

  def call(conn, _opts), do: conn

  defp read(conn, length) do
    case Plug.Conn.read_body(conn, length: length) do
      {:ok, body, conn} ->
        conn
        |> Plug.Conn.put_private(:ehos_raw_body, body)
        |> Plug.Conn.delete_req_header("content-type")

      {:more, _partial, conn} ->
        too_large(conn, "The document is larger than #{length} bytes.")

      {:error, reason} ->
        raise Plug.BadRequestError, message: "cannot read the body: #{inspect(reason)}"
    end
  end

  defp multipart?(conn) do
    case Plug.Conn.get_req_header(conn, "content-type") do
      [type | _] -> match?({:ok, "multipart", "form-data", _}, Utils.content_type(type))
      [] -> false
    end
  end

  defp read_parts(conn, opts) do
    case unbroken_parts(conn, opts) do
      {:ok, %{manifest: [manifest], graph: graph}, conn} ->
        conn
        |> Plug.Conn.put_private(:ehos_raw_body, manifest)
        |> Plug.Conn.put_private(:ehos_graph_documents, Enum.reverse(graph))
        |> Plug.Conn.delete_req_header("content-type")

      {:ok, _parts, conn} ->
        invalid(conn, "A deployment's multipart body needs exactly one part named manifest.")

      {:error, conn, refuse} ->
        refuse.(conn)
    end
  end

  # Plug raises when the body ends before its closing boundary: what was sent is no multipart body.
  defp unbroken_parts(conn, opts) do
    parts(conn, opts, %{manifest: [], graph: []})
  rescue
    _error in RuntimeError ->
      {:error, conn,
       &invalid(&1, "A deployment's multipart body ends before its last part does.")}
  end

  # Each part by its name, read whole or refused; past the documents a deployment may carry, the
  # rest is left unread.
  defp parts(conn, %{documents: %{most: most}}, %{graph: graph} = parts)
       when length(graph) > most,
       do: {:ok, parts, conn}

  defp parts(conn, opts, parts) do
    case Plug.Conn.read_part_headers(conn, length: @headers_length) do
      {:ok, headers, conn} ->
        part(conn, opts, parts, name(headers))

      {:done, conn} ->
        {:ok, parts, conn}

      {:error, :too_large, conn} ->
        {:error, conn,
         &too_large(&1, "A part's headers are larger than #{@headers_length} bytes.")}
    end
  end

  defp part(conn, opts, parts, "manifest"), do: body(conn, opts, parts, :manifest, opts.length)

  defp part(conn, opts, parts, "graph"),
    do: body(conn, opts, parts, :graph, opts.documents.length)

  defp part(conn, _opts, _parts, _name) do
    {:error, conn,
     &invalid(&1, "A deployment's multipart body has parts named manifest and graph alone.")}
  end

  # Plug's `:length` is checked between the chunks it reads, so a part that arrives in one chunk
  # comes back whole past it; the part's own size is what is bounded, and at most one chunk more
  # than it is ever held.
  defp body(conn, opts, parts, key, length) do
    case Plug.Conn.read_part_body(conn, length: length, read_length: length) do
      {:ok, body, conn} when byte_size(body) <= length ->
        parts(conn, opts, Map.update!(parts, key, &[body | &1]))

      {_ok_or_more, _body, conn} ->
        what = if key == :manifest, do: "The manifest", else: "A graph document"
        {:error, conn, &too_large(&1, "#{what} is larger than #{length} bytes.")}

      # Only once the body has ended, which a part whose headers were read cannot have.
      {:done, conn} ->
        {:ok, parts, conn}
    end
  end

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

  defp too_large(conn, message) do
    conn
    |> EhosWeb.APIRefusal.refuse(:request_entity_too_large, :too_large, message)
    |> Plug.Conn.halt()
  end

  defp invalid(conn, message) do
    conn
    |> EhosWeb.APIRefusal.refuse(:unprocessable_entity, :invalid, message)
    |> Plug.Conn.halt()
  end
end

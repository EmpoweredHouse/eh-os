defmodule EhosWeb.Plugs.DeploymentParts do
  @moduledoc """
  Reads a deployment's `multipart/form-data` body, the manifest with the application's graph
  documents (D-123, #785), which `EhosWeb.Plugs.RawBody` set aside unread. It runs in
  `EhosWeb.DeploymentController`, after the router's pipeline has authenticated the caller, so
  nobody without a credential makes EHOS read more than a manifest's worth of anything.

  The first part is named `manifest`, its bytes as they are, kept as `conn.private[:ehos_raw_body]`
  as a body of `application/json` is; each part after it is named `graph`, one domain's document,
  kept in order as `conn.private[:ehos_graph_documents]`. Each is read under a limit of its own,
  and at most one chunk of `@read_length` past it is held. Parts stop being read once there is one
  document more than `:most`, which `Ehos.Deployments.deploy/5` then refuses, recorded; with
  `documents: false`, as for a preview, which reads none, they stop after the manifest.

      plug EhosWeb.Plugs.DeploymentParts, manifest: 1_048_576, document: 1_048_576, most: 16

  Answered here, and not recorded, as a body past its length or a missing parameter is not: 413 for
  a part past its limit, or headers past theirs; 422 for a first part that is not the manifest, a
  second manifest, a part of another name, or a body that ends before its last part does. Each
  such answer closes the connection, so the server reads nothing more of the body to keep it.
  """

  @behaviour Plug

  alias EhosWeb.APIRefusal
  alias Plug.Conn
  alias Plug.Conn.Utils

  # A part's headers are a disposition and perhaps a type: far less than Plug's 64 KB.
  @headers_length 8_192
  # How much is read at a time; a part is held at most this much past its limit (Plug checks the
  # limit between reads).
  @read_length 65_536

  @impl true
  def init(opts), do: opts |> Keyword.put_new(:documents, true) |> Map.new()

  @impl true
  def call(%Conn{private: %{ehos_multipart: type}} = conn, opts) do
    conn = Conn.put_req_header(conn, "content-type", type)

    result =
      with {:ok, manifest, conn} <- first(conn, opts),
           {:ok, graph, conn} <- documents(conn, opts, []) do
        {:ok, manifest, graph, conn}
      end

    case result do
      {:ok, manifest, graph, conn} ->
        conn
        |> Conn.put_private(:ehos_raw_body, manifest)
        |> Conn.put_private(:ehos_graph_documents, graph)
        |> Conn.delete_req_header("content-type")

      {:error, conn, status, code, message} ->
        conn
        |> Conn.put_resp_header("connection", "close")
        |> APIRefusal.refuse(status, code, message)
        |> Conn.halt()
    end
  end

  def call(conn, _opts), do: conn

  defp first(conn, opts) do
    case headers(conn) do
      {:ok, "manifest", conn} ->
        body(conn, opts.manifest, "The manifest")

      {:ok, _name, conn} ->
        invalid(conn, "The first part of a deployment's body is its manifest.")

      {:done, conn} ->
        invalid(conn, "A deployment's body holds its manifest, and holds no part.")

      error ->
        error
    end
  end

  defp documents(conn, %{documents: false}, _graph), do: {:ok, [], conn}

  defp documents(conn, %{most: most}, graph) when length(graph) > most,
    do: {:ok, Enum.reverse(graph), conn}

  defp documents(conn, opts, graph) do
    case headers(conn) do
      {:ok, "graph", conn} ->
        with {:ok, document, conn} <- body(conn, opts.document, "A graph document") do
          documents(conn, opts, [document | graph])
        end

      {:ok, "manifest", conn} ->
        invalid(conn, "A deployment's body holds one manifest.")

      {:ok, _name, conn} ->
        invalid(conn, "After its manifest, a deployment's body holds parts named graph alone.")

      {:done, conn} ->
        {:ok, Enum.reverse(graph), conn}

      error ->
        error
    end
  end

  defp headers(conn) do
    case reading(conn, &Conn.read_part_headers(&1, length: @headers_length)) do
      {:ok, headers, conn} ->
        {:ok, name(headers), conn}

      {:done, conn} ->
        {:done, conn}

      {:error, :too_large, conn} ->
        {:error, conn, :request_entity_too_large, :too_large,
         "A part's headers are larger than #{@headers_length} bytes."}

      error ->
        error
    end
  end

  defp body(conn, length, what) do
    case reading(conn, &Conn.read_part_body(&1, length: length, read_length: @read_length)) do
      {:ok, body, conn} when byte_size(body) <= length ->
        {:ok, body, conn}

      {:error, _conn, _status, _code, _message} = error ->
        error

      {_ok_or_more, _body, conn} ->
        {:error, conn, :request_entity_too_large, :too_large,
         "#{what} is larger than #{length} bytes."}
    end
  end

  # Plug raises when the body ends before its closing boundary, and a read the adapter could not
  # make is a request that cannot be read, as `EhosWeb.Plugs.RawBody` answers one.
  defp reading(conn, read) do
    read.(conn)
  rescue
    error in RuntimeError ->
      if error.message =~ "body terminated too soon",
        do: invalid(conn, "A deployment's body ends before its last part does."),
        else: reraise(error, __STACKTRACE__)

    error in MatchError ->
      reraise Plug.BadRequestError,
              [message: "cannot read the body: #{inspect(error.term)}"],
              __STACKTRACE__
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

  defp invalid(conn, message), do: {:error, conn, :unprocessable_entity, :invalid, message}
end

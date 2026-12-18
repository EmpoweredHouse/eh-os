defmodule EhosWeb.Plugs.RawBody do
  @moduledoc """
  Reads the body of the requests that take a document as it was sent, before `Plug.Parsers`
  decodes it, and keeps it in `conn.private[:ehos_raw_body]`.

  A manifest is validated from its bytes (D-38), and a body that is not JSON must reach
  `Ehos.Applications.submit_manifest/2` to be refused and recorded, not be turned into a 400 by
  the parser. The request's content type is removed once its body is read, so `Plug.Parsers`
  decodes nothing: a multipart parser, given the body that is left, would answer 400.

      plug EhosWeb.Plugs.RawBody, paths: [["api", "v1", "applications", "manifests"]], length: 1_048_576

  A body longer than `length` is answered 413 here, before the parsers would read the rest of it,
  and the request goes no further. It is read through `EhosWeb.Plugs.BodyReader` (D-250): past
  64 KiB, only from a caller whose credential verifies, in one of the node's places, and answered
  as that module says otherwise.

  On a path of `multipart`, a body of `multipart/form-data` is a deployment's manifest with its
  graph documents, which `EhosWeb.Plugs.DeploymentParts` reads part by part once the
  caller is authenticated. Here nothing of it is read: its content type is moved to
  `conn.private[:ehos_multipart]`, so `Plug.Parsers` leaves the body to that plug, and an answer
  given before that plug read it to its end closes the connection.

      plug EhosWeb.Plugs.RawBody, paths: […], length: 1_048_576, multipart: [["api", "v1", "deployments"]]

  A segment of a `multipart` path may be `:any`, which takes any one segment there, as a route's
  parameter does: a build's body at `/api/v1/applications/:name/builds`.
  """

  @behaviour Plug

  alias EhosWeb.Plugs.BodyReader
  alias Plug.Conn.Utils

  @impl true
  def init(opts),
    do:
      opts
      |> Keyword.take([:paths, :length, :multipart])
      |> Map.new()
      |> Map.put_new(:multipart, [])

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: path} = conn, %{paths: paths} = opts) do
    cond do
      multipart_path?(path, opts.multipart) and multipart?(conn) -> set_aside(conn)
      path in paths -> read(conn, opts.length)
      true -> conn
    end
  end

  def call(conn, _opts), do: conn

  # A path of `multipart` may name a segment `:any`, as a route's parameter: a build's application.
  defp multipart_path?(path, multipart), do: Enum.any?(multipart, &same_path?(&1, path))

  defp same_path?([], []), do: true
  defp same_path?([:any | rest], [_segment | path]), do: same_path?(rest, path)
  defp same_path?([segment | rest], [segment | path]), do: same_path?(rest, path)
  defp same_path?(_multipart, _path), do: false

  defp multipart?(conn) do
    case Plug.Conn.get_req_header(conn, "content-type") do
      [type | _] -> match?({:ok, "multipart", "form-data", _}, Utils.content_type(type))
      [] -> false
    end
  end

  # An answer to a body not read to its end, a 401 or a preview's, closes the connection, so the
  # server does not read what is left of it to keep the connection open.
  defp set_aside(conn) do
    [type | _] = Plug.Conn.get_req_header(conn, "content-type")

    conn
    |> Plug.Conn.put_private(:ehos_multipart, type)
    |> Plug.Conn.delete_req_header("content-type")
    |> Plug.Conn.register_before_send(fn conn ->
      if conn.private[:ehos_multipart_read],
        do: conn,
        else: Plug.Conn.put_resp_header(conn, "connection", "close")
    end)
  end

  # D-250: past 64 KiB, only for a caller whose credential verifies, in one of the node's places.
  defp read(conn, length) do
    case BodyReader.read_body(conn, length: length) do
      {:ok, body, conn} ->
        conn
        |> Plug.Conn.put_private(:ehos_raw_body, body)
        |> Plug.Conn.delete_req_header("content-type")

      {:more, _partial, conn} ->
        conn
        |> EhosWeb.APIRefusal.refuse(
          :request_entity_too_large,
          :too_large,
          too_large(conn, length)
        )
        |> Plug.Conn.halt()

      {:error, reason} ->
        raise Plug.BadRequestError, message: "cannot read the body: #{inspect(reason)}"
    end
  catch
    {BodyReader, _refusal, _conn, _detail} = thrown -> BodyReader.refusal(thrown)
  end

  # Past 64 KiB, a document is read on only when it says its length (BodyReader).
  defp too_large(conn, length) do
    if Plug.Conn.get_req_header(conn, "content-length") == [],
      do:
        "A document past #{BodyReader.default_bytes()} bytes must say its length in Content-Length.",
      else: "The document is larger than #{length} bytes."
  end
end

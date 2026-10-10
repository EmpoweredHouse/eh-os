defmodule EhosWeb.Plugs.RawBody do
  @moduledoc """
  Reads the body of the requests that take a document as it was sent, before `Plug.Parsers`
  decodes it, and keeps it in `conn.private[:ehos_raw_body]`.

  A manifest is validated from its bytes (D-38), and a body that is not JSON must reach
  `Ehos.Applications.submit_manifest/2` to be refused and recorded, not be turned into a 400 by
  the parser. The request's content type is removed once its body is read, so `Plug.Parsers`
  decodes nothing: a multipart parser, given the body that is left, would answer 400.

      plug EhosWeb.Plugs.RawBody, paths: [["api", "applications", "manifests"]], length: 1_048_576

  A body longer than `length` is answered 413 here, before the parsers would read the rest of it,
  and the request goes no further.
  """

  @behaviour Plug

  @impl true
  def init(opts), do: Map.new(Keyword.take(opts, [:paths, :length]))

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: path} = conn, %{paths: paths, length: length}) do
    if path in paths, do: read(conn, length), else: conn
  end

  def call(conn, _opts), do: conn

  defp read(conn, length) do
    case Plug.Conn.read_body(conn, length: length) do
      {:ok, body, conn} ->
        conn
        |> Plug.Conn.put_private(:ehos_raw_body, body)
        |> Plug.Conn.delete_req_header("content-type")

      {:more, _partial, conn} ->
        conn
        |> Plug.Conn.put_status(:request_entity_too_large)
        |> Phoenix.Controller.json(%{
          # docs/refusals.md's words (#335).
          error: "too_large",
          message: "The document is larger than #{length} bytes."
        })
        |> Plug.Conn.halt()

      {:error, reason} ->
        raise Plug.BadRequestError, message: "cannot read the body: #{inspect(reason)}"
    end
  end
end

defmodule EhosWeb.Plugs.CloseAfterLargeBody do
  @moduledoc """
  Closes an HTTP/1 connection after the answer to a request whose body is past 64 KiB, or does not
  say its length (D-250).

  A route may answer without reading the body: a refusal, a route that takes none, a content type
  no parser reads. Bandit then reads what is left of the body, up to 8 MB, to keep the connection
  open for the next request, unless the answer closes it. Closed, a caller without a credential
  costs a node no more than the 64 KiB `EhosWeb.Plugs.BodyReader` reads, whatever the route.
  """

  @behaviour Plug

  alias EhosWeb.Plugs.{BodyReader, OAuthRefusals}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if large?(conn),
      do: Plug.Conn.register_before_send(conn, &OAuthRefusals.close/1),
      else: conn
  end

  # A body past the default, or one sent in chunks, whose length nobody knows until it ends.
  defp large?(conn) do
    case {Plug.Conn.get_req_header(conn, "content-length"),
          Plug.Conn.get_req_header(conn, "transfer-encoding")} do
      {[], []} -> false
      {[length], []} -> not within_default?(Integer.parse(length))
      _chunked_or_repeated -> true
    end
  end

  defp within_default?({bytes, ""}), do: bytes <= BodyReader.default_bytes()
  defp within_default?(_malformed), do: false
end

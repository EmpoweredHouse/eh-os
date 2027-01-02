defmodule EhosWeb.Plugs.CloseAfterLargeBody do
  @moduledoc """
  Closes an HTTP/1 connection after the answer to a request whose body is past 64 KiB, or does not
  say its length (D-250).

  A route may answer without reading the body: a refusal, a route that takes none, a content type
  no parser reads. Bandit then reads what is left of the body, up to 8 MB, to keep the connection
  open for the next request, unless the answer closes it. Closed, a caller without a credential
  costs a node no more than the 64 KiB `EhosWeb.Plugs.BodyReader` reads, whatever the route.

  The static files, the sockets and the plain-HTTP redirect answer before the endpoint's own plugs
  run, so this wraps the endpoint's `call/2` from outside, as `EhosWeb.Endpoint.DefaultHeaders` does,
  with `@before_compile #{inspect(__MODULE__)}` placed after `use Phoenix.Endpoint`.
  """

  @behaviour Plug

  alias EhosWeb.Plugs.{BodyReader, OAuthRefusals}

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts), do: conn |> unquote(__MODULE__).call([]) |> super(opts)
    end
  end

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if says_at_most?(conn, BodyReader.default_bytes()),
      do: conn,
      else: Plug.Conn.register_before_send(conn, &OAuthRefusals.close/1)
  end

  @doc """
  Whether the request's headers say that its body is at most `max` bytes, or name no body at all.
  A body sent in chunks, whose length nobody knows until it ends, and a repeated or malformed
  length do not say so.
  """
  @spec says_at_most?(Plug.Conn.t(), pos_integer()) :: boolean()
  def says_at_most?(conn, max) do
    case {Plug.Conn.get_req_header(conn, "content-length"),
          Plug.Conn.get_req_header(conn, "transfer-encoding")} do
      {[], []} -> true
      {[length], []} -> within?(Integer.parse(length), max)
      _chunked_or_repeated -> false
    end
  end

  defp within?({bytes, ""}, max), do: bytes in 0..max
  defp within?(_malformed, _max), do: false
end

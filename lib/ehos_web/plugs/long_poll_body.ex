defmodule EhosWeb.Plugs.LongPollBody do
  @moduledoc """
  Refuses a request to the LiveView socket's long-poll whose body is past 512 KiB, or does not say
  its length, before any of it is read (D-46, D-250).

  Phoenix reads up to 8 MB there from anyone, a caller without an account included, and has no
  option to lower it: 64 requests that never end took more memory than the governance plane has.
  The refusal is a 413 that closes an HTTP/1 connection, in the JSON the long-poll answers with, so
  the browser's client connects again.

  The bound is two of the largest messages the WebSocket takes (256 KiB each,
  `EhosWeb.Endpoint`), since the client joins the messages a page sends at once into one request:
  a form's field that lost the focus and the form's submit, each with the whole form.

  Phoenix dispatches the sockets before the endpoint's own plugs, so this wraps the endpoint's
  `call/2` from outside, as `EhosWeb.Endpoint.DefaultHeaders` does, with
  `@before_compile #{inspect(__MODULE__)}` placed after `use Phoenix.Endpoint`.
  """

  @behaviour Plug

  alias EhosWeb.Plugs.{CloseAfterLargeBody, OAuthRefusals}

  @path ["live", "longpoll"]
  @max_bytes 524_288

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts) do
        case unquote(__MODULE__).call(conn, []) do
          %Plug.Conn{halted: true} = refused -> refused
          conn -> super(conn, opts)
        end
      end
    end
  end

  @doc "The most a long-poll request's body may say it carries: 512 KiB."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_info: @path} = conn, _opts) do
    if bounded?(conn), do: conn, else: refuse(conn)
  end

  def call(conn, _opts), do: conn

  # Phoenix reads the body of a POST alone, so a POST must say its length, zero included.
  defp bounded?(%Plug.Conn{method: "POST"} = conn) do
    Plug.Conn.get_req_header(conn, "content-length") != [] and
      CloseAfterLargeBody.says_at_most?(conn, @max_bytes)
  end

  defp bounded?(conn), do: CloseAfterLargeBody.says_at_most?(conn, @max_bytes)

  defp refuse(conn) do
    conn
    |> OAuthRefusals.close()
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(413, ~s({"status":413}))
    |> Plug.Conn.halt()
  end
end

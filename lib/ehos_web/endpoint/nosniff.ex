defmodule EhosWeb.Endpoint.Nosniff do
  @moduledoc """
  Says `X-Content-Type-Options: nosniff` on every answer the endpoint gives, so a browser never
  reads one as another type than it names (#794): the API's answers, some of which carry text other
  applications wrote, the console's pages, the LiveView long-poll, the static files, a plain-HTTP
  redirect and every error the endpoint renders. Bandit's own answers to a request it cannot parse,
  which carry no body, never reach the endpoint.

  A plug in the endpoint would not reach them all: the sockets are dispatched before it, and
  Phoenix renders an error raised before the router from the connection as the endpoint received
  it. So, rather than a plug, this wraps the endpoint's `call/2` from outside Phoenix's own, with
  `@before_compile #{inspect(__MODULE__)}` placed after `use Phoenix.Endpoint`.
  """

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts) do
        conn
        |> Plug.Conn.put_resp_header("x-content-type-options", "nosniff")
        |> super(opts)
      end
    end
  end
end

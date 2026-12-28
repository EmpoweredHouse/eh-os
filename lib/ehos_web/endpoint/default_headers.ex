defmodule EhosWeb.Endpoint.DefaultHeaders do
  @moduledoc """
  Puts the headers that protect a browser on every answer the endpoint gives: the API's answers,
  some of which carry text other applications wrote, the LiveView long-poll, the static files, a
  plain-HTTP redirect and every error the endpoint renders.

  - `X-Content-Type-Options: nosniff`: a browser never reads an answer as another type than it
    names.
  - `Content-Security-Policy`: an answer opened as a page loads nothing, runs nothing and is shown
    in no frame. The console's pages, which need more, get a policy of their own in place of this
    one (`EhosWeb.Router`'s `:browser`).
  - `Referrer-Policy`: another site learns the console's origin at most, never the address of the
    page. The same value as Phoenix gives the console's pages.

  Bandit's own answers to a request it cannot parse, which carry no body, never reach the endpoint.

  A plug in the endpoint would not reach them all: the sockets are dispatched before it, and
  Phoenix renders an error raised before the router from the connection as the endpoint received
  it. So, rather than a plug, this wraps the endpoint's `call/2` from outside Phoenix's own, with
  `@before_compile #{inspect(__MODULE__)}` placed after `use Phoenix.Endpoint`.
  """

  @headers [
    {"x-content-type-options", "nosniff"},
    {"content-security-policy",
     "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"},
    {"referrer-policy", "strict-origin-when-cross-origin"}
  ]

  @doc "The headers, by name, that an answer has unless what makes it says another value."
  @spec headers() :: [{String.t(), String.t()}]
  def headers, do: @headers

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts) do
        conn
        |> Plug.Conn.merge_resp_headers(unquote(__MODULE__).headers())
        |> super(opts)
      end
    end
  end
end

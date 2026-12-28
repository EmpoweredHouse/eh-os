defmodule EhosWeb.Endpoint.ForceSSLFirst do
  @moduledoc """
  Redirects a request that arrived over plain HTTP before the endpoint serves anything of it, when
  the governance plane ends the console's TLS itself (D-117, `EhosWeb.Plugs.ForceSSL`): the
  LiveView socket's WebSocket and long-poll included.

  A plug in the endpoint would not reach those: `use Phoenix.Endpoint` dispatches the sockets
  before any plug the endpoint declares. So, as `EhosWeb.Endpoint.DefaultHeaders` does, this wraps the
  endpoint's `call/2` from outside Phoenix's own, with `@before_compile #{inspect(__MODULE__)}`
  placed after `use Phoenix.Endpoint` and before DefaultHeaders', so that a redirect has them too.
  """

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      alias EhosWeb.Plugs.ForceSSL

      # Set up once, as a plug in the endpoint was; whether it is on is still asked per request.
      @force_ssl ForceSSL.init([])

      defoverridable call: 2

      def call(conn, opts) do
        case ForceSSL.call(conn, @force_ssl) do
          %Plug.Conn{halted: true} = redirected -> redirected
          conn -> super(conn, opts)
        end
      end
    end
  end
end

defmodule EhosWeb.TLSTransport do
  @moduledoc """
  Thousand Island's TLS transport for the console's HTTPS listener, with a bound on the handshake
  (D-117).

  The governance plane ends the console's TLS itself, so a client that opens a connection and
  then sends nothing, or a hello and nothing after, holds one of its connections. Thousand Island
  waits on `:ssl.handshake/1` without a limit, and its `read_timeout` starts only once the
  handshake is done; this transport gives the handshake ten seconds (`config :ehos,
  EhosWeb.TLSTransport, handshake_timeout:`, in milliseconds) and closes the connection after.
  Everything else is `ThousandIsland.Transports.SSL`'s.
  """

  @behaviour ThousandIsland.Transport

  alias ThousandIsland.Transports.SSL

  @impl ThousandIsland.Transport
  def handshake(socket) do
    timeout = Application.get_env(:ehos, __MODULE__, [])[:handshake_timeout] || 10_000

    case :ssl.handshake(socket, timeout) do
      {:ok, socket, _protocol_extensions} -> {:ok, socket}
      {:ok, socket} -> {:ok, socket}
      other -> other
    end
  end

  @impl ThousandIsland.Transport
  defdelegate listen(port, options), to: SSL

  @impl ThousandIsland.Transport
  defdelegate accept(listener_socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate upgrade(socket, options), to: SSL

  @impl ThousandIsland.Transport
  defdelegate controlling_process(socket, pid), to: SSL

  @impl ThousandIsland.Transport
  defdelegate recv(socket, length, timeout), to: SSL

  @impl ThousandIsland.Transport
  defdelegate send(socket, data), to: SSL

  @impl ThousandIsland.Transport
  defdelegate sendfile(socket, filename, offset, length), to: SSL

  @impl ThousandIsland.Transport
  defdelegate getopts(socket, options), to: SSL

  @impl ThousandIsland.Transport
  defdelegate setopts(socket, options), to: SSL

  @impl ThousandIsland.Transport
  defdelegate shutdown(socket, way), to: SSL

  @impl ThousandIsland.Transport
  defdelegate close(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate sockname(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate peername(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate peercert(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate secure?(), to: SSL

  @impl ThousandIsland.Transport
  defdelegate getstat(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate negotiated_protocol(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate connection_information(socket), to: SSL
end

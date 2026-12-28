defmodule EhosWeb.TLSTransport do
  @moduledoc """
  Accepts the console's HTTPS connections, as Thousand Island's transport for its listener
  (D-117): a TCP connection from the
  ingress controller, which opens with a PROXY protocol v2 header naming the client, then TLS.

  The governance plane ends the console's TLS itself and the ingress controller passes the
  console's address through unopened, so every connection reaches it from the ingress controller's
  address. Traefik says whose it is first, in a PROXY v2 header (its `ServersTransportTCP`), and
  this transport reads it before the handshake. That gives the governance plane what it needs to
  bound one client's share:

  - a client holds at most `connections_per_client` connections at once (100 unless configured);
    one more is closed before its handshake, so no client can take all of the listener's. An IPv6
    client is counted by its /64, which one holder commonly has whole;
  - a connection must send its header and finish its handshake within `handshake_timeout`
    milliseconds (ten seconds unless configured), or it is closed;
  - `Plug.Conn`'s `remote_ip` is the client's, as the header says (`peername/1`).

  It holds only as far as the client's own address reaches the ingress controller: the installer
  keeps it there (Traefik's Service with `externalTrafficPolicy: Local`), and where something in
  front hides it, every client counts as one.

  A connection without a valid header is closed: only the ingress controller is meant to reach
  this port. The header is read when Thousand Island first asks for the peer's address, before
  the handshake, so such a connection is closed before Thousand Island's connection telemetry
  starts. The header is believed as it comes, so a pod in the cluster that reaches the port
  directly can name any address, and so use up that address's share or set the `remote_ip` a
  request is seen from. EHOS decides three things by it, each by `client_address/1`: the log-in
  page's count of a client's passwords, the data gateway's bound on a source's requests, and the
  count of the requests that bring no proof of who sends them (`EhosWeb.AnonymousCalls`). Such a
  pod can use up another client's share of each, and have an alert name it (`Ehos.Alerts`). A `LOCAL` header, which Traefik sends for
  its own health checks, and a `PROXY` one whose family is unspecified count against the address
  the connection comes from. Checking and counting a client's connections are two steps,
  so connections opened at the same instant may pass the limit by a few.

  The TLS options are the listener's own, set aside when it listens and used for each handshake.
  Settings: `config :ehos, EhosWeb.TLSTransport, connections_per_client: …, handshake_timeout: …`.
  """

  @behaviour ThousandIsland.Transport

  alias ThousandIsland.Transports.{SSL, TCP}

  # The options of a TCP listener; every other one the listener is given is TLS's.
  @tcp_options [
    :ip,
    :backlog,
    :nodelay,
    :send_timeout,
    :send_timeout_close,
    :reuseaddr,
    :linger,
    :buffer,
    :recbuf,
    :sndbuf,
    :keepalive,
    :inet6,
    :ipv6_v6only
  ]

  @signature <<13, 10, 13, 10, 0, 13, 10, 81, 85, 73, 84, 10>>

  @doc "The registry that counts each client's open connections; started with the endpoint."
  @spec clients() :: atom()
  def clients, do: EhosWeb.TLSTransport.Clients

  @impl ThousandIsland.Transport
  def listen(port, options) do
    {tcp, ssl} =
      Enum.split_with(options, fn
        {key, _value} -> key in @tcp_options
        key -> key in @tcp_options
      end)

    with {:ok, listener} <- TCP.listen(port, tcp),
         {:ok, port} <- :inet.port(listener) do
      :persistent_term.put({__MODULE__, port}, ssl)
      {:ok, listener}
    end
  end

  @impl ThousandIsland.Transport
  defdelegate accept(listener_socket), to: TCP

  @impl ThousandIsland.Transport
  def handshake(socket) do
    with {:ok, client} <- client(socket),
         :ok <- admit(client),
         {:ok, port} <- :inet.port(socket),
         {:ok, tls} <-
           tls_handshake(socket, :persistent_term.get({__MODULE__, port}), deadline()) do
      {:ok, tls}
    else
      {:error, reason} ->
        _ = :gen_tcp.close(socket)
        {:error, reason}
    end
  end

  # The client the header names, read once in the connection's process: Thousand Island asks for
  # the peer's address before the handshake, and keeps what it is told (`peername/1`).
  defp client(socket) do
    case Process.get({__MODULE__, :client}) do
      nil ->
        proxied_client(socket)

      client ->
        {:ok, client}
    end
  end

  defp proxied_client(socket) do
    with {:ok, client} <- proxy_header(socket, deadline()) do
      Process.put({__MODULE__, :client}, client)
      {:ok, client}
    end
  end

  # One deadline for the header and the handshake, from the first time either is waited for.
  defp deadline do
    case Process.get({__MODULE__, :deadline}) do
      nil ->
        deadline = System.monotonic_time(:millisecond) + setting(:handshake_timeout, 10_000)
        Process.put({__MODULE__, :deadline}, deadline)
        deadline

      deadline ->
        deadline
    end
  end

  defp tls_handshake(socket, options, deadline) do
    case :ssl.handshake(socket, options, remaining(deadline)) do
      {:ok, tls, _protocol_extensions} -> {:ok, tls}
      {:ok, tls} -> {:ok, tls}
      {:error, reason} -> {:error, reason}
    end
  end

  # PROXY protocol v2 (haproxy's proxy-protocol.txt, section 2.2): the signature, the version and
  # command, the family, the length of what follows, then the addresses and any TLVs.
  defp proxy_header(socket, deadline) do
    with {:ok, <<@signature, version_command, family, length::16>>} <-
           :gen_tcp.recv(socket, 16, remaining(deadline)),
         {:ok, rest} <- recv_exactly(socket, length, deadline) do
      client(version_command, family, rest, socket)
    else
      {:ok, _not_a_header} -> {:error, :no_proxy_header}
      {:error, reason} -> {:error, reason}
    end
  end

  defp recv_exactly(_socket, 0, _deadline), do: {:ok, <<>>}

  defp recv_exactly(socket, length, deadline),
    do: :gen_tcp.recv(socket, length, remaining(deadline))

  # PROXY over TCP4 or TCP6: the source address and port.
  defp client(0x21, 0x11, <<a, b, c, d, _destination::32, port::16, _rest::binary>>, _socket),
    do: {:ok, {{a, b, c, d}, port}}

  defp client(0x21, 0x21, <<source::binary-size(16), _destination::128, port::16, _::binary>>, _) do
    <<a::16, b::16, c::16, d::16, e::16, f::16, g::16, h::16>> = source
    {:ok, {{a, b, c, d, e, f, g, h}, port}}
  end

  # LOCAL, the proxy's own connection, and PROXY with an unspecified family: the address the
  # connection comes from, as the protocol says.
  defp client(0x20, _family, _rest, socket), do: :inet.peername(socket)
  defp client(0x21, 0x00, _rest, socket), do: :inet.peername(socket)
  defp client(_version_command, _family, _rest, _socket), do: {:error, :unsupported_proxy_header}

  # One more connection of the client's, counted while this process lives; the registry forgets it
  # when the connection ends.
  defp admit({address, _port}) do
    limit = setting(:connections_per_client, 100)
    counted = counted_as(address)

    if length(Registry.lookup(clients(), counted)) < limit do
      {:ok, _owner} = Registry.register(clients(), counted, nil)
      :ok
    else
      :ok = Ehos.Alerts.refused(client_address(address))
      {:error, :too_many_connections_from_client}
    end
  end

  @doc """
  The address a client is counted as: an IPv4 address written as IPv6 (`::ffff:a.b.c.d`) is that
  IPv4 address, and any other IPv6 address is its /64, which one holder commonly has whole.
  """
  @spec counted_as(:inet.ip_address()) :: :inet.ip_address()
  def counted_as({0, 0, 0, 0, 0, 0xFFFF, ab, cd}),
    do: {div(ab, 256), rem(ab, 256), div(cd, 256), rem(cd, 256)}

  def counted_as({a, b, c, d, _e, _f, _g, _h}), do: {a, b, c, d, 0, 0, 0, 0}
  def counted_as(address), do: address

  @doc "The client a request counts as, as `counted_as/1` says, written as an address."
  @spec client_address(:inet.ip_address()) :: String.t()
  def client_address(remote_ip), do: remote_ip |> counted_as() |> :inet.ntoa() |> to_string()

  defp remaining(deadline), do: max(deadline - System.monotonic_time(:millisecond), 0)

  defp setting(key, default), do: Application.get_env(:ehos, __MODULE__, [])[key] || default

  @impl ThousandIsland.Transport
  def upgrade(socket, options), do: SSL.upgrade(socket, options)

  # A socket is TCP until its handshake, TLS after.
  defp transport(socket) when is_port(socket), do: TCP
  defp transport(_tls_socket), do: SSL

  @impl ThousandIsland.Transport
  def controlling_process(socket, pid), do: transport(socket).controlling_process(socket, pid)

  @impl ThousandIsland.Transport
  def recv(socket, length, timeout), do: transport(socket).recv(socket, length, timeout)

  @impl ThousandIsland.Transport
  def send(socket, data), do: transport(socket).send(socket, data)

  @impl ThousandIsland.Transport
  def sendfile(socket, filename, offset, length),
    do: transport(socket).sendfile(socket, filename, offset, length)

  @impl ThousandIsland.Transport
  def getopts(socket, options), do: transport(socket).getopts(socket, options)

  @impl ThousandIsland.Transport
  def setopts(socket, options), do: transport(socket).setopts(socket, options)

  @impl ThousandIsland.Transport
  def shutdown(socket, way), do: transport(socket).shutdown(socket, way)

  @impl ThousandIsland.Transport
  def close(socket), do: transport(socket).close(socket)

  @impl ThousandIsland.Transport
  def sockname(socket), do: transport(socket).sockname(socket)

  # Before the handshake, the header is read here: a connection without a valid one is closed.
  @impl ThousandIsland.Transport
  def peername(socket) when is_port(socket) do
    with {:error, reason} <- client(socket) do
      _ = :gen_tcp.close(socket)
      {:error, reason}
    end
  end

  def peername(tls_socket) do
    case Process.get({__MODULE__, :client}) do
      nil -> SSL.peername(tls_socket)
      client -> {:ok, client}
    end
  end

  @impl ThousandIsland.Transport
  defdelegate peercert(socket), to: SSL

  @impl ThousandIsland.Transport
  def secure?, do: true

  @impl ThousandIsland.Transport
  def getstat(socket), do: transport(socket).getstat(socket)

  @impl ThousandIsland.Transport
  defdelegate negotiated_protocol(socket), to: SSL

  @impl ThousandIsland.Transport
  defdelegate connection_information(socket), to: SSL
end

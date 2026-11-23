defmodule Ehos.Relay.Handler do
  @moduledoc """
  One connection through the data relay (D-194): the data gateway names an instance in one line,
  `<host>:<port>` and a line feed; the relay connects to it if the chart lists the host and the
  port is the instances', answers one zero byte, and from then copies the bytes each way. A line
  that is late, too long or names anything else closes the connection without an answer.

  The bytes are the client's TLS with the instance, which the relay never ends: it reads nothing
  of a session (D-149).
  """

  use ThousandIsland.Handler

  alias Ehos.Relay.Settings

  # The gateway sends the line as soon as it connects; a host name is at most 253 bytes.
  @header_ms 5_000
  @header_max 256
  @connect_ms 5_000
  @connected <<0>>

  @impl ThousandIsland.Handler
  def handle_connection(socket, %Settings{} = settings) do
    deadline = System.monotonic_time(:millisecond) + @header_ms

    with {:ok, line} <- header(socket, "", deadline),
         {:ok, host} <- listed(line, settings),
         {:ok, upstream} <- connect(host, settings.instance_port),
         :ok <- ThousandIsland.Socket.send(socket, @connected) do
      {:continue, upstream}
    else
      _refused -> {:close, nil}
    end
  end

  @impl ThousandIsland.Handler
  def handle_data(data, _socket, upstream) do
    case :gen_tcp.send(upstream, data) do
      :ok -> {:continue, upstream}
      {:error, _reason} -> {:close, upstream}
    end
  end

  @impl ThousandIsland.Handler
  def handle_close(_socket, upstream), do: close(upstream)

  @impl ThousandIsland.Handler
  def handle_error(_reason, _socket, upstream), do: close(upstream)

  @impl ThousandIsland.Handler
  def handle_shutdown(_socket, upstream), do: close(upstream)

  @impl GenServer
  def handle_info({:tcp, upstream, data}, {socket, upstream}) do
    with :ok <- ThousandIsland.Socket.send(socket, data),
         :ok <- :inet.setopts(upstream, active: :once) do
      {:noreply, {socket, upstream}}
    else
      _failed -> {:stop, :normal, {socket, upstream}}
    end
  end

  def handle_info({:tcp_closed, upstream}, {socket, upstream}),
    do: {:stop, :normal, {socket, upstream}}

  def handle_info({:tcp_error, upstream, _reason}, {socket, upstream}),
    do: {:stop, :normal, {socket, upstream}}

  defp header(socket, read, deadline) do
    left = deadline - System.monotonic_time(:millisecond)

    with true <- left > 0,
         {:ok, data} <- ThousandIsland.Socket.recv(socket, 0, left) do
      line(socket, read <> data, deadline)
    else
      _late_or_closed -> :error
    end
  end

  defp line(socket, read, deadline) do
    case :binary.split(read, "\n") do
      # The gateway sends nothing after the line until the relay answers.
      [line, ""] when byte_size(line) < @header_max -> {:ok, line}
      [_line, _more] -> :error
      [_partial] when byte_size(read) < @header_max -> header(socket, read, deadline)
      [_partial] -> :error
    end
  end

  defp listed(line, %Settings{instances: instances, instance_port: port}) do
    port = Integer.to_string(port)

    case String.split(line, ":") do
      [host, ^port] -> if host in instances, do: {:ok, host}, else: :error
      _other -> :error
    end
  end

  defp connect(host, port) do
    :gen_tcp.connect(
      String.to_charlist(host),
      port,
      # As the gateway's own connection: a database that stops reading fails a send within 30
      # seconds and closes the socket.
      [
        :binary,
        active: :once,
        nodelay: true,
        send_timeout: 30_000,
        send_timeout_close: true
      ],
      @connect_ms
    )
  end

  defp close(nil), do: :ok
  defp close(upstream), do: :gen_tcp.close(upstream)
end

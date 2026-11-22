defmodule Ehos.Gateway.Tunnel do
  @moduledoc """
  One tunnel: the WebSocket of one client connection, piped to its session's instance over a TCP
  connection the gateway opened before the upgrade (D-149, D-179). Binary frames carry the bytes
  both ways, in order, with nothing added; the gateway reads none of them, since TLS runs inside
  between the client and PostgreSQL.

  It closes, with D-179's codes, when the client ends the connection (1000), a text frame comes
  (1003), the session ends or reaches its end (4001 with the end reason), or nothing came from the
  client for ninety seconds, a pong included (1000). When the instance ends the connection, it
  first asks the replica's check whether the session has ended, since ending a session ends its
  connections too, and so when the connection fails: 4001 with the end reason if it has, 1000 if not or if no answer comes within
  five seconds; what the client sends meanwhile is dropped. It pings the client
  every thirty seconds. Each open and close is logged with the session, the source address and
  the bytes each way, and each close is reported at the replica's next check.
  """

  @behaviour WebSock

  require Logger

  alias Ehos.Gateway.{Checker, Tunnels}
  alias EhosTunnel.Protocol

  # How long a tunnel whose instance closed waits for the check's answer: the governance plane
  # answers in milliseconds, and the client's connection is dead meanwhile.
  @ask_timeout 5_000

  @typedoc "What the router hands the tunnel at the upgrade."
  @type state :: %{
          required(:socket) => :gen_tcp.socket(),
          required(:tunnel) => String.t(),
          required(:session) => String.t(),
          required(:source) => String.t(),
          required(:expires_at) => DateTime.t(),
          optional(atom()) => term()
        }

  @impl true
  def init(state) do
    :ok = Tunnels.register(Map.get(state, :tunnels, Tunnels), state.tunnel, state.session)
    :ok = :inet.setopts(state.socket, active: :once)
    Process.send_after(self(), :tick, Protocol.ping_interval())
    Process.send_after(self(), {:session_ended, "expired"}, until(state.expires_at))

    Logger.info("Tunnel #{state.tunnel} of session #{state.session} opened from #{state.source}")

    {:ok,
     Map.merge(state, %{bytes_in: 0, bytes_out: 0, seen: now(), reason: "closed", asking: false})}
  end

  @impl true
  def handle_in({_data, opcode: :binary}, %{asking: true} = state),
    do: {:ok, %{state | seen: now()}}

  def handle_in({data, opcode: :binary}, state) do
    case :gen_tcp.send(state.socket, data) do
      :ok ->
        {:ok, %{state | bytes_in: state.bytes_in + byte_size(data), seen: now()}}

      {:error, reason} ->
        {:stop, :normal, Protocol.close_code(:normal), %{state | reason: unsent(reason)}}
    end
  end

  def handle_in({_data, opcode: :text}, state),
    do:
      {:stop, :normal, {Protocol.close_code(:text_frame), "binary frames only"},
       %{state | reason: "text frame"}}

  @impl true
  def handle_control({_data, opcode: _ping_or_pong}, state), do: {:ok, %{state | seen: now()}}

  @impl true
  def handle_info({:tcp, socket, data}, %{socket: socket} = state) do
    :ok = :inet.setopts(socket, active: :once)
    {:push, {:binary, data}, %{state | bytes_out: state.bytes_out + byte_size(data)}}
  end

  # A reset comes as a close, since the connection does not ask for `show_econnreset`. An error
  # such as a timeout comes first, and its close after it, while the tunnel is already asking.
  def handle_info({:tcp_closed, socket}, %{socket: socket, asking: false} = state),
    do: asked("instance closed", state)

  def handle_info({:tcp_error, socket, _reason}, %{socket: socket, asking: false} = state),
    do: asked("instance failed", state)

  def handle_info(answer, %{asking: true} = state) when answer in [:not_ended, :unanswered],
    do: {:stop, :normal, Protocol.close_code(:normal), state}

  def handle_info({:session_ended, reason}, state),
    do:
      {:stop, :normal, {Protocol.close_code(:session_ended), reason},
       %{state | reason: "session " <> reason}}

  def handle_info(:tick, state) do
    if now() - state.seen > Protocol.silence_timeout() do
      {:stop, :normal, {Protocol.close_code(:normal), "idle"}, %{state | reason: "idle"}}
    else
      Process.send_after(self(), :tick, Protocol.ping_interval())
      {:push, {:ping, ""}, state}
    end
  end

  def handle_info(_message, state), do: {:ok, state}

  @impl true
  def terminate(reason, state) do
    _closed = :gen_tcp.close(state.socket)
    Checker.closed(Map.get(state, :checker, Checker), state.tunnel, state.session)
    why = closed_reason(reason, state)

    Logger.info(
      "Tunnel #{state.tunnel} of session #{state.session} from #{state.source} closed " <>
        "(#{why}): #{state.bytes_in} bytes in, #{state.bytes_out} out"
    )

    :ok
  end

  defp asked(reason, state) do
    :ok = Checker.ask(Map.get(state, :checker, Checker), state.session)
    Process.send_after(self(), :unanswered, @ask_timeout)
    {:ok, %{state | asking: true, reason: reason}}
  end

  defp unsent(:timeout), do: "instance not reading"
  defp unsent(_reason), do: "instance closed"

  defp closed_reason(:normal, state), do: Map.get(state, :reason, "closed")
  defp closed_reason(:remote, _state), do: "client closed"
  defp closed_reason({:remote, _code, _text}, _state), do: "client closed"
  defp closed_reason(:shutdown, _state), do: "gateway stopping"
  defp closed_reason(:timeout, _state), do: "idle"
  defp closed_reason(_other, _state), do: "gateway error"

  defp until(at), do: max(DateTime.diff(at, DateTime.utc_now(), :millisecond), 0)
  defp now, do: System.monotonic_time(:millisecond)
end

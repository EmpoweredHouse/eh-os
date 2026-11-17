defmodule Ehos.Gateway.TunnelTest do
  # The tunnel's callbacks alone, as Bandit calls them once the WebSocket is open (D-179).
  use ExUnit.Case, async: true

  alias Ehos.Gateway.Tunnel

  setup do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    {:ok, instance} = :gen_tcp.accept(listen)

    state = %{
      socket: socket,
      tunnel: Ecto.UUID.generate(),
      session: Ecto.UUID.generate(),
      source: "203.0.113.7",
      expires_at: DateTime.add(DateTime.utc_now(), 3_600),
      bytes_in: 0,
      bytes_out: 0,
      seen: System.monotonic_time(:millisecond),
      reason: "closed",
      # No check runs here: a close reported to a name nobody holds goes nowhere.
      checker: :no_checker
    }

    %{state: state, instance: instance}
  end

  test "passes a binary frame to the instance, counting its bytes", c do
    assert {:ok, %{bytes_in: 5}} = Tunnel.handle_in({"hello", opcode: :binary}, c.state)
    assert {:ok, "hello"} = :gen_tcp.recv(c.instance, 0, 1_000)
  end

  test "passes the instance's bytes to the client as a binary frame", c do
    assert {:push, {:binary, "row"}, %{bytes_out: 3}} =
             Tunnel.handle_info({:tcp, c.state.socket, "row"}, c.state)
  end

  test "closes with D-179's codes: a text frame, an ended session, the instance gone" do
    state = %{socket: :socket}

    assert {:stop, :normal, {1003, "binary frames only"}, _state} =
             Tunnel.handle_in({"SELECT 1", opcode: :text}, Map.put(state, :reason, ""))

    assert {:stop, :normal, {4001, "revoked"}, _state} =
             Tunnel.handle_info({:session_ended, "revoked"}, Map.put(state, :reason, ""))

    assert {:stop, :normal, 1000, %{reason: "instance closed"}} =
             Tunnel.handle_info({:tcp_closed, :socket}, Map.put(state, :reason, ""))

    assert {:stop, :normal, 1000, %{reason: "instance failed"}} =
             Tunnel.handle_info({:tcp_error, :socket, :econnreset}, Map.put(state, :reason, ""))
  end

  test "pings a client that spoke lately, and closes one silent past ninety seconds", c do
    assert {:push, {:ping, ""}, _state} = Tunnel.handle_info(:tick, c.state)

    silent = %{c.state | seen: System.monotonic_time(:millisecond) - 91_000}
    assert {:stop, :normal, {1000, "idle"}, _state} = Tunnel.handle_info(:tick, silent)
  end

  test "takes a pong as the client speaking, and ignores what it does not know", c do
    long_ago = System.monotonic_time(:millisecond) - 60_000

    assert {:ok, %{seen: seen}} =
             Tunnel.handle_control({"", opcode: :pong}, %{c.state | seen: long_ago})

    assert seen > long_ago
    assert Tunnel.handle_info(:unknown, c.state) == {:ok, c.state}
  end

  test "closes the instance's connection when it ends, whatever ended it", c do
    for reason <- [:normal, :remote, {:remote, 1000, ""}, :shutdown, :timeout, {:error, :closed}] do
      assert Tunnel.terminate(reason, c.state) == :ok
    end

    assert {:error, :closed} = :gen_tcp.recv(c.instance, 0, 1_000)
  end
end

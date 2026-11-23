defmodule Ehos.RelayTest do
  # Not async: the relay's connections are processes of their own that reach the instance through
  # its mock, so the mock is global.
  use Ehos.DataCase, async: false

  alias Ehos.Gateway.InstanceImpl
  alias Ehos.Relay
  alias Ehos.Relay.Settings

  @moduletag evidence: "D-194"

  setup do
    Hammox.set_mox_global()
    Hammox.stub_with(Ehos.Relay.InstanceMock, Ehos.Relay.InstanceImpl)
    instance = echo_instance()

    settings = %Settings{
      instances: ["127.0.0.1"],
      instance_port: instance,
      port: 0,
      health_port: 4001,
      max_connections: 10
    }

    options =
      Keyword.put(Relay.listener_options(settings), :transport_options, ip: {127, 0, 0, 1})

    relay = start_supervised!({ThousandIsland, options})
    {:ok, {_address, port}} = ThousandIsland.listener_info(relay)

    %{relay: port, instance: instance}
  end

  test "starts its probes and its listener, and refuses to start on settings it could not read",
       c do
    settings = %Settings{
      instances: ["shared-rw.ehos-data.svc"],
      instance_port: 5432,
      port: 5433,
      health_port: 4001,
      max_connections: 1_000
    }

    assert [{Bandit, health}, {ThousandIsland, listener}] = Relay.children(settings: settings)
    assert health[:plug] == {Ehos.Relay.Health, settings: settings}
    assert health[:port] == 4001
    assert listener == Relay.listener_options(settings)
    assert listener[:transport_options][:keepalive]

    assert_raise RuntimeError, "cannot start the data relay: EHOS_RELAY is not set", fn ->
      Relay.children(settings_error: "EHOS_RELAY is not set")
    end

    assert is_integer(c.relay)
  end

  test "carries the gateway's bytes both ways to a listed instance, after its zero byte", c do
    assert {:ok, socket} =
             InstanceImpl.connect({"127.0.0.1", c.relay}, "127.0.0.1", c.instance, 5_000)

    :ok = :gen_tcp.send(socket, "SELECT 1")
    assert :gen_tcp.recv(socket, 0, 5_000) == {:ok, "SELECT 1"}
  end

  test "closes without an answer a line that names a host or a port it does not list", c do
    for line <- [
          "localhost:#{c.instance}\n",
          "127.0.0.1:#{c.instance + 1}\n",
          "127.0.0.1\n",
          "127.0.0.1:#{c.instance}:1\n",
          "127.0.0.1:#{c.instance}\nSELECT 1"
        ] do
      socket = relay_socket(c)
      :ok = :gen_tcp.send(socket, line)
      assert :gen_tcp.recv(socket, 0, 5_000) == {:error, :closed}
    end

    assert InstanceImpl.connect({"127.0.0.1", c.relay}, "localhost", c.instance, 5_000) ==
             {:error, :relay_refused}
  end

  test "takes a line sent in parts, and closes one longer than 255 bytes", c do
    socket = relay_socket(c)
    :ok = :gen_tcp.send(socket, "127.0.")
    Process.sleep(50)
    :ok = :gen_tcp.send(socket, "0.1:#{c.instance}\n")
    assert :gen_tcp.recv(socket, 1, 5_000) == {:ok, <<0>>}

    long = relay_socket(c)
    :ok = :gen_tcp.send(long, String.duplicate("a", 256))
    assert :gen_tcp.recv(long, 0, 5_000) == {:error, :closed}
  end

  test "closes the gateway's connection when the instance closes its own", c do
    {:ok, socket} = InstanceImpl.connect({"127.0.0.1", c.relay}, "127.0.0.1", c.instance, 5_000)

    :ok = :gen_tcp.send(socket, "close")
    assert :gen_tcp.recv(socket, 0, 5_000) == {:error, :closed}
  end

  test "refuses a connection to the relay when it is not reachable" do
    {:ok, listen} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listen)
    :ok = :gen_tcp.close(listen)

    assert InstanceImpl.connect({"127.0.0.1", port}, "127.0.0.1", 5432, 1_000) ==
             {:error, :econnrefused}
  end

  defp relay_socket(c) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", c.relay, [:binary, active: false])
    socket
  end

  # An instance that sends back what it is sent, and closes on "close".
  defp echo_instance do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    accept = fn accept -> echo_accept(listen, accept) end
    pid = spawn_link(fn -> accept.(accept) end)
    :ok = :gen_tcp.controlling_process(listen, pid)
    port
  end

  defp echo_accept(listen, accept) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        pid = spawn(fn -> echo(socket) end)
        :ok = :gen_tcp.controlling_process(socket, pid)
        accept.(accept)

      {:error, _closed} ->
        :ok
    end
  end

  defp echo(socket) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, "close"} -> :gen_tcp.close(socket)
      {:ok, data} -> echo(socket, :gen_tcp.send(socket, data))
      {:error, _closed} -> :ok
    end
  end

  defp echo(socket, :ok), do: echo(socket)
  defp echo(_socket, {:error, _closed}), do: :ok
end

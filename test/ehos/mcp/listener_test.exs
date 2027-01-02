defmodule Ehos.Mcp.ListenerTest do
  # The role's listener with its own options, over real connections: what `Ehos.Mcp.children/1`
  # gives Bandit, with the probes' plug in place of the endpoint, so a request needs no token.
  use ExUnit.Case, async: true

  alias Ehos.Mcp.Settings

  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "unused",
    token_file: "unused",
    issuer: "https://ehos.test",
    request_state_key_file: "unused"
  }

  setup do
    {Bandit, listener} = Ehos.Mcp.children(settings: @settings) |> List.last()

    bandit =
      start_supervised!(
        {Bandit, Keyword.merge(listener, plug: Ehos.Mcp.Health, ip: :loopback, port: 0)}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    %{port: port}
  end

  test "a connection past the 8 open waits in line, and is served once one closes after 2 seconds without a request",
       c do
    idle = for _connection <- 1..8, do: connect(c)
    waiting = connect(c)
    :ok = :gen_tcp.send(waiting, live())

    assert :gen_tcp.recv(waiting, 0, 1_000) == {:error, :timeout}
    # Past the 2 seconds. A busy machine may close the idle ones later; the listener itself closes
    # the one in line after 5.
    assert {:ok, "HTTP/1.1 200 OK" <> _rest} = :gen_tcp.recv(waiting, 0, 10_000)
    assert Enum.map(idle, &:gen_tcp.recv(&1, 0, 10_000)) == List.duplicate({:error, :closed}, 8)
  end

  test "a connection that sends its headers a piece at a time keeps its place, and one in line past 5 seconds is closed",
       c do
    slow = for _connection <- 1..8, do: connect(c)
    waiting = connect(c)
    :ok = :gen_tcp.send(waiting, live())

    for piece <- String.graphemes("GET /health/live HTTP/1.1\r\n") do
      Enum.each(slow, &(:ok = :gen_tcp.send(&1, piece)))
      Process.sleep(300)
    end

    assert :gen_tcp.recv(waiting, 0, 0) == {:error, :closed}
  end

  defp connect(c) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", c.port, [:binary, active: false])
    socket
  end

  defp live, do: "GET /health/live HTTP/1.1\r\nhost: mcp\r\n\r\n"
end

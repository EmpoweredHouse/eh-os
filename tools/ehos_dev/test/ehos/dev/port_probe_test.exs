defmodule Ehos.Dev.PortProbeImplTest do
  # Against a socket this test opens on the loopback address, and an address routed nowhere.
  use ExUnit.Case, async: true

  alias Ehos.Dev.PortProbeImpl

  test "answers open for a port that listens, and refused once it is closed" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :open

    :ok = :gen_tcp.close(listener)
    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :refused
  end

  # TEST-NET-1 is routed nowhere, and 1 millisecond ends the wait before any answer could come:
  # the connection times out, or fails at once where the machine has no route.
  test "answers silent for a connection that gets no answer" do
    assert PortProbeImpl.answer({192, 0, 2, 1}, 22, 1) == :silent
  end
end

defmodule Ehos.Dev.PortProbeImplTest do
  # Against a socket this test opens on the loopback address, so nothing leaves the machine.
  use ExUnit.Case, async: true

  alias Ehos.Dev.PortProbeImpl

  test "answers open for a port that listens, and refused once it is closed" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :open

    :ok = :gen_tcp.close(listener)
    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :refused
  end

  # Port 0 cannot be connected to: the connection fails on this machine, as an unreachable one does.
  test "answers silent for a connection that fails without a refusal" do
    assert PortProbeImpl.answer({127, 0, 0, 1}, 0, 1_000) == :silent
  end
end

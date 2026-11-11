defmodule Ehos.Dev.PortProbeImplTest do
  # Against a socket this test opens on the loopback address, and an address no packet leaves for.
  use ExUnit.Case, async: true

  alias Ehos.Dev.PortProbeImpl

  test "answers open for a port that listens, and refused once it is closed" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :open

    :ok = :gen_tcp.close(listener)
    assert PortProbeImpl.answer({127, 0, 0, 1}, port, 1_000) == :refused
  end

  # The kernel fails a TCP connection to the broadcast address itself, before any packet leaves:
  # macOS with eafnosupport, Linux with enetunreach, with a network or without. The timeout is not
  # tried: nothing makes a connection time out without a network that drops it.
  test "answers silent for a connection that fails without a refusal" do
    assert PortProbeImpl.answer({255, 255, 255, 255}, 22, 1_000) == :silent
  end
end

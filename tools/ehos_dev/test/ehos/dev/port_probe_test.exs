defmodule Ehos.Dev.PortProbeImplTest do
  # Against a socket this test opens on the loopback address, so nothing leaves the machine.
  use ExUnit.Case, async: true

  alias Ehos.Dev.PortProbeImpl

  test "answers true for a port that listens, and false once it is closed" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    assert PortProbeImpl.open?({127, 0, 0, 1}, port, 1_000) == true

    :ok = :gen_tcp.close(listener)
    assert PortProbeImpl.open?({127, 0, 0, 1}, port, 1_000) == false
  end
end

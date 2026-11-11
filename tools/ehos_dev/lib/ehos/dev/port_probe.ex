defmodule Ehos.Dev.PortProbe do
  @moduledoc """
  Whether a TCP port of an address answers, as a way out: `mix ehos.server.check` tries the
  server's ports from outside with it. The check takes it in its `run/1` options, defaulting to
  `Ehos.Dev.PortProbeImpl`; a test gives `Ehos.Dev.PortProbeMock` and says which ports answer
  (D-160).
  """

  @doc """
  Whether a TCP connection to `port` of `address` opens within `timeout` milliseconds. A refused
  connection, one that times out and an unreachable address all answer `false`.
  """
  @callback open?(address :: :inet.ip_address(), port :: :inet.port_number(), timeout()) ::
              boolean()
end

defmodule Ehos.Dev.PortProbeImpl do
  @moduledoc """
  A TCP connection from this machine, closed as soon as it opens. Erlang bounds its start by the
  timeout on every system, where macOS's `nc -w` bounds only idleness.
  """

  @behaviour Ehos.Dev.PortProbe

  @impl true
  def open?(address, port, timeout) do
    case :gen_tcp.connect(address, port, [:binary, active: false], timeout) do
      {:ok, socket} ->
        :ok = :gen_tcp.close(socket)
        true

      {:error, _reason} ->
        false
    end
  end
end

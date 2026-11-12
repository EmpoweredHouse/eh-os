defmodule Ehos.Dev.PortProbe do
  @moduledoc """
  Whether a TCP port of an address answers, as a way out: `mix ehos.server.check` tries the
  server's ports from outside with it. The check takes it in its `run/1` options, defaulting to
  `Ehos.Dev.PortProbeImpl`; a test gives `Ehos.Dev.PortProbeMock` and says which ports answer
  (D-160).
  """

  @doc """
  How `port` of `address` answers a TCP connection within `timeout` milliseconds: `:open` when the
  connection opens, `:refused` when it is refused, usually by the host, which then shows that
  a firewall let it through, and `:silent` when nothing answers, as when a firewall drops it or the
  address is unreachable.
  """
  @callback answer(address :: :inet.ip_address(), port :: :inet.port_number(), timeout()) ::
              :open | :refused | :silent
end

defmodule Ehos.Dev.PortProbeImpl do
  @moduledoc """
  A TCP connection from this machine, closed as soon as it opens. Erlang bounds its start by the
  timeout on every system, where macOS's `nc -w` bounds only idleness.
  """

  @behaviour Ehos.Dev.PortProbe

  @impl true
  def answer(address, port, timeout) do
    case :gen_tcp.connect(address, port, [:binary, active: false], timeout) do
      {:ok, socket} ->
        :ok = :gen_tcp.close(socket)
        :open

      {:error, :econnrefused} ->
        :refused

      {:error, _timeout_or_unreachable} ->
        :silent
    end
  end
end

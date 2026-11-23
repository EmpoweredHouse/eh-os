defmodule Ehos.Gateway.Instance do
  @moduledoc """
  Opens the TCP connection a tunnel carries to its session's instance, at the host and port the
  governance plane named, through the data relay in the instances' namespace, whose pods alone
  an instance admits a session's role from (D-149, D-194).

  A behaviour, so the gateway's tests can reach an instance of their own
  (`Ehos.Gateway.InstanceMock`, stubbed with `Ehos.Gateway.InstanceImpl`); the implementation is
  chosen at compile time with `config :ehos, Ehos.Gateway.Instance, impl: …` (D-160).
  """

  @doc """
  Connects to `host` on `port` through the relay at `relay`, within `timeout` milliseconds for
  each step, as a binary socket in passive mode owned by the caller. The socket carries the
  instance's bytes alone: the relay's answer is read before it is returned.
  """
  @callback connect(
              relay :: {String.t(), :inet.port_number()},
              host :: String.t(),
              port :: :inet.port_number(),
              timeout :: pos_integer()
            ) :: {:ok, :gen_tcp.socket()} | {:error, term()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Gateway.InstanceImpl do
  @moduledoc """
  `Ehos.Gateway.Instance` with `:gen_tcp`: it names the instance to the relay in one line,
  `<host>:<port>` and a line feed, and waits for the relay's zero byte, which says it reached the
  instance (`Ehos.Relay.Handler`).
  """

  @behaviour Ehos.Gateway.Instance

  @impl true
  def connect({relay, relay_port}, host, port, timeout) do
    with {:ok, socket} <- open(relay, relay_port, timeout),
         do: through(socket, "#{host}:#{port}\n", timeout)
  end

  defp open(relay, relay_port, timeout),
    do:
      :gen_tcp.connect(
        String.to_charlist(relay),
        relay_port,
        # A database that stops reading makes a send fail within 30 seconds, and closes the
        # socket, so the tunnel can still close at its end.
        [:binary, active: false, nodelay: true, send_timeout: 30_000, send_timeout_close: true],
        timeout
      )

  defp through(socket, line, timeout) do
    with :ok <- :gen_tcp.send(socket, line),
         {:ok, <<0>>} <- :gen_tcp.recv(socket, 1, timeout) do
      {:ok, socket}
    else
      _refused ->
        :gen_tcp.close(socket)
        {:error, :relay_refused}
    end
  end
end

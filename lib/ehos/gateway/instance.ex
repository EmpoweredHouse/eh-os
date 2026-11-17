defmodule Ehos.Gateway.Instance do
  @moduledoc """
  Opens the TCP connection a tunnel carries to its session's instance, at the host and port the
  governance plane named (D-149).

  A behaviour, so the gateway's tests can reach an instance of their own
  (`Ehos.Gateway.InstanceMock`, stubbed with `Ehos.Gateway.InstanceImpl`); the implementation is
  chosen at compile time with `config :ehos, Ehos.Gateway.Instance, impl: …` (D-160).
  """

  @doc """
  Connects to `host` on `port` within `timeout` milliseconds, as a binary socket in passive mode
  owned by the caller.
  """
  @callback connect(host :: String.t(), port :: :inet.port_number(), timeout :: pos_integer()) ::
              {:ok, :gen_tcp.socket()} | {:error, term()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Gateway.InstanceImpl do
  @moduledoc "`Ehos.Gateway.Instance` with `:gen_tcp`."

  @behaviour Ehos.Gateway.Instance

  @impl true
  def connect(host, port, timeout),
    do:
      :gen_tcp.connect(
        String.to_charlist(host),
        port,
        # A database that stops reading makes a send fail within 30 seconds, and closes the
        # socket, so the tunnel can still close at its end.
        [:binary, active: false, nodelay: true, send_timeout: 30_000, send_timeout_close: true],
        timeout
      )
end

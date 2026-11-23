defmodule Ehos.Relay.Instance do
  @moduledoc """
  Opens the data relay's connection to an instance it lists, for one connection of the data
  gateway (D-194).

  A behaviour, so the relay's tests reach an instance of their own (`Ehos.Relay.InstanceMock`,
  stubbed with `Ehos.Relay.InstanceImpl`); the implementation is chosen at compile time with
  `config :ehos, Ehos.Relay.Instance, impl: …` (D-160).
  """

  @doc """
  Connects to `host` on `port` within `timeout` milliseconds, as a binary socket that delivers
  one message at a time (`active: :once`) to the caller, which owns it.
  """
  @callback connect(host :: String.t(), port :: :inet.port_number(), timeout :: pos_integer()) ::
              {:ok, :gen_tcp.socket()} | {:error, term()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Relay.InstanceImpl do
  @moduledoc "`Ehos.Relay.Instance` with `:gen_tcp`."

  @behaviour Ehos.Relay.Instance

  @impl true
  def connect(host, port, timeout),
    do:
      :gen_tcp.connect(
        String.to_charlist(host),
        port,
        # As the gateway's own connection: a database that stops reading fails a send within 30
        # seconds and closes the socket. Keepalive finds an instance gone without a word.
        [
          :binary,
          active: :once,
          nodelay: true,
          keepalive: true,
          send_timeout: 30_000,
          send_timeout_close: true
        ],
        timeout
      )
end

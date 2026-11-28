defmodule Ehos.Operator.Nats.Connector do
  @moduledoc """
  Starts the operator's supervised connection to NATS (D-206). A behaviour, as every way out of
  EHOS is (`Ehos.Operator.Nats.ConnectorMock` in tests, D-160); the implementation is
  `Ehos.Operator.Nats.ConnectorImpl`, chosen at compile time with
  `config :ehos, Ehos.Operator.Nats.Connector, impl: …`.
  """

  @doc """
  Starts a process, linked to the caller, that connects to NATS with `options`, a
  `Gnat.ConnectionSupervisor`'s, and connects again whenever the connection is lost. It answers at
  once: a server that does not answer yet is tried again by the process.
  """
  @callback start_link(options :: map()) :: GenServer.on_start()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Operator.Nats.ConnectorImpl do
  @moduledoc """
  `Ehos.Operator.Nats.Connector` through gnat's `Gnat.ConnectionSupervisor`, which connects again
  every `backoff_period` and logs each attempt that fails.
  """

  @behaviour Ehos.Operator.Nats.Connector

  @impl true
  def start_link(options), do: Gnat.ConnectionSupervisor.start_link(options)
end

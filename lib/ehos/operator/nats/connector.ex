defmodule Ehos.Operator.Nats.Connector do
  @moduledoc """
  Starts the operator's supervised connection to NATS, opens one of its own for a teardown, and
  sends requests over either (D-206). A behaviour, as every way out of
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

  @doc """
  Sends `body` on `subject` over `connection`, a connection's name or pid, and answers the body of
  the reply, or `{:error, :timeout}` when none comes within `timeout` milliseconds, or
  `{:error, :not_connected}` when the connection is not there.
  """
  @callback request(
              connection :: atom() | pid(),
              subject :: String.t(),
              body :: iodata(),
              timeout :: pos_integer()
            ) :: {:ok, binary()} | {:error, :timeout | :not_connected}

  @doc """
  Opens a connection of its own with `settings`, a `Gnat` connection's, for a few requests and
  `close/1`: one that is not supervised and not connected again.
  """
  @callback connect(settings :: map()) :: {:ok, pid()} | {:error, term()}

  @doc "Closes a connection `connect/1` opened."
  @callback close(connection :: pid()) :: :ok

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

  @impl true
  def request(connection, subject, body, timeout) do
    case Gnat.request(connection, subject, body, receive_timeout: timeout) do
      {:ok, %{body: reply}} -> {:ok, reply}
      {:error, :timeout} -> {:error, :timeout}
    end
  catch
    # A name with no connection behind it, while the supervisor connects again.
    :exit, _reason -> {:error, :not_connected}
  end

  @impl true
  def connect(settings), do: Gnat.start_link(settings)

  @impl true
  def close(connection), do: Gnat.stop(connection)
end

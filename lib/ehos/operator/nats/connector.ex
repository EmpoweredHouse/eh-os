defmodule Ehos.Operator.Nats.Connector do
  @moduledoc """
  Starts the operator's supervised connection to NATS, opens one of its own for a teardown, and
  sends requests over either (D-206). A behaviour, as every way out of
  EHOS is (`Ehos.Operator.Nats.ConnectorMock` in tests, D-160); the implementation is
  `Ehos.Operator.Nats.ConnectorImpl`, chosen at compile time with
  `config :ehos, Ehos.Operator.Nats.Connector, impl: …`.
  """

  @typedoc "Why a request got no reply."
  @type failure :: :timeout | :no_responders | :not_connected | :refused | :too_large

  @doc """
  Starts a process, linked to the caller, that connects to NATS with `options`, a
  `Gnat.ConnectionSupervisor`'s, and connects again whenever the connection is lost. It answers at
  once: a server that does not answer yet is tried again by the process.
  """
  @callback start_link(options :: map()) :: GenServer.on_start()

  @doc """
  Sends `body` on `subject` over `connection`, a connection's name or pid, and answers the body of
  the reply; or `{:error, :timeout}` when none comes within `timeout` milliseconds,
  `{:error, :no_responders}` when nothing listens and the connection was opened to say so,
  `{:error, :not_connected}` when the connection is not there, `{:error, :too_large}` when the
  message is larger than the server takes, and `{:error, :refused}` when it refuses to send for
  another reason.
  """
  @callback request(
              connection :: atom() | pid(),
              subject :: String.t(),
              body :: iodata(),
              timeout :: pos_integer()
            ) :: {:ok, binary()} | {:error, failure()}

  @doc """
  Sends `body` with `headers` on `subject` over `connection` and answers the body of the reply, as
  `c:request/4` does: for a message JetStream keeps, whose reply is its acknowledgement (D-216).
  """
  @callback publish(
              connection :: atom() | pid(),
              subject :: String.t(),
              body :: iodata(),
              headers :: [{String.t(), String.t()}],
              timeout :: pos_integer()
            ) :: {:ok, binary()} | {:error, failure()}

  @doc """
  Opens a connection of its own with `settings`, a `Gnat` connection's, for a few requests and
  `close/1`: one that is not supervised, not connected again, and not linked to the caller, so a
  refused handshake or a lost connection is an error, not the caller's exit.
  """
  @callback connect(settings :: map()) :: {:ok, pid()} | {:error, term()}

  @doc "Closes a connection `connect/1` opened, also one that is gone already."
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
      {:error, reason} when reason in [:timeout, :no_responders] -> {:error, reason}
      {:error, :max_payload_exceeded} -> {:error, :too_large}
      {:error, _payload_or_inbox} -> {:error, :refused}
    end
  catch
    # A name with no connection behind it, while the supervisor connects again, or a connection
    # that went.
    :exit, _reason -> {:error, :not_connected}
  end

  @impl true
  def publish(connection, subject, body, headers, timeout) do
    case Gnat.request(connection, subject, body, headers: headers, receive_timeout: timeout) do
      {:ok, %{body: reply}} -> {:ok, reply}
      {:error, reason} when reason in [:timeout, :no_responders] -> {:error, reason}
      # #2124: gnat sends nothing past the server's `max_payload`, which no later try changes.
      {:error, :max_payload_exceeded} -> {:error, :too_large}
      {:error, _payload_or_inbox} -> {:error, :refused}
    end
  catch
    :exit, _reason -> {:error, :not_connected}
  end

  @impl true
  def connect(settings), do: GenServer.start(Gnat, settings)

  @impl true
  def close(connection) do
    Gnat.stop(connection)
    :ok
  catch
    :exit, _gone -> :ok
  end
end

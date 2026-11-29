defmodule Ehos.BusProxy.Nats do
  @moduledoc """
  How a bus proxy talks to NATS (D-206): one supervised connection, as the proxy's user, and the
  few operations it needs on it. A behaviour, as every way out of EHOS is
  (`Ehos.BusProxy.NatsMock` in tests, D-160); the implementation is `Ehos.BusProxy.NatsImpl`,
  chosen at compile time with `config :ehos, Ehos.BusProxy.Nats, impl: …`.
  """

  @typedoc "Why an operation got no answer."
  @type failure :: :timeout | :no_responders | :not_connected | :refused | :too_large

  @typedoc "A NATS header, its name in lower case."
  @type header :: {String.t(), String.t()}

  @typedoc "A message NATS delivered: its subject, body, headers, reply subject and status."
  @type delivered :: %{
          required(:topic) => String.t(),
          required(:body) => binary(),
          optional(:reply_to) => String.t(),
          optional(:headers) => [header()],
          optional(:status) => String.t(),
          optional(:sid) => term()
        }

  @doc """
  Starts a process, linked to the caller, that holds a connection to NATS under the name in
  `options`, a `Gnat.ConnectionSupervisor`'s, and connects again whenever it is lost. It answers at
  once: a server that does not answer yet is tried again by the process.
  """
  @callback start_link(options :: map()) :: GenServer.on_start()

  @doc "Whether the connection registered as `connection` is there now."
  @callback connected?(connection :: atom()) :: boolean()

  @doc """
  Sends `body` with `headers` on `subject` and answers the body of the reply; or a `t:failure/0`:
  `:timeout` when none comes within `timeout` milliseconds, `:no_responders` when nothing listens on
  the subject, `:not_connected` when the connection is not there, `:too_large` when the message is
  larger than the server takes, `:refused` when the connection refuses to send it otherwise.
  """
  @callback request(
              connection :: atom(),
              subject :: String.t(),
              body :: iodata(),
              headers :: [header()],
              timeout :: pos_integer()
            ) :: {:ok, binary()} | {:error, failure()}

  @doc """
  Subscribes the caller to `subject`, so that each message on it comes as `{:msg, t:delivered/0}`,
  and answers the subscription.
  """
  @callback subscribe(connection :: atom(), subject :: String.t()) ::
              {:ok, term()} | {:error, :not_connected}

  @doc "Ends the caller's subscription `subscription`; `:ok` also when the connection is gone."
  @callback unsubscribe(connection :: atom(), subscription :: term()) :: :ok

  @doc "Sends `body` on `subject`, with replies to `reply_to`, waiting for no answer."
  @callback publish(
              connection :: atom(),
              subject :: String.t(),
              body :: iodata(),
              reply_to :: String.t() | nil
            ) :: :ok | {:error, :not_connected}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.BusProxy.NatsImpl do
  @moduledoc """
  `Ehos.BusProxy.Nats` through gnat: `Gnat.ConnectionSupervisor` holds the connection under its
  name and connects again every `backoff_period`.
  """

  @behaviour Ehos.BusProxy.Nats

  @impl true
  def start_link(options), do: Gnat.ConnectionSupervisor.start_link(options)

  @impl true
  def connected?(connection), do: is_pid(GenServer.whereis(connection))

  @impl true
  def request(connection, subject, body, headers, timeout) do
    options = [receive_timeout: timeout] ++ if(headers == [], do: [], else: [headers: headers])

    case Gnat.request(connection, subject, body, options) do
      {:ok, %{status: "503"}} -> {:error, :no_responders}
      {:ok, %{body: reply}} -> {:ok, reply}
      {:error, reason} when reason in [:timeout, :no_responders] -> {:error, reason}
      {:error, :max_payload_exceeded} -> {:error, :too_large}
      {:error, _other} -> {:error, :refused}
    end
  catch
    # A name with no connection behind it, while the supervisor connects again.
    :exit, _reason -> {:error, :not_connected}
  end

  @impl true
  def subscribe(connection, subject) do
    Gnat.sub(connection, self(), subject)
  catch
    :exit, _reason -> {:error, :not_connected}
  end

  @impl true
  def unsubscribe(connection, subscription) do
    Gnat.unsub(connection, subscription)
    :ok
  catch
    :exit, _reason -> :ok
  end

  @impl true
  def publish(connection, subject, body, reply_to) do
    Gnat.pub(connection, subject, body, if(reply_to, do: [reply_to: reply_to], else: []))
  catch
    :exit, _reason -> {:error, :not_connected}
  end
end

defmodule Ehos.BusProxy.Proxy do
  @moduledoc """
  What each request to a bus proxy is served with: its configuration, the name of its NATS
  connection, the registry that holds the polls in progress, and the count of publishes in
  progress with its bound. It holds no credential: the user's seed stays in the configuration's
  function, which neither inspection nor a crash report shows.
  """

  alias Ehos.BusProxy.Config

  @enforce_keys [
    :config,
    :inbox_prefix,
    :connection,
    :polls,
    :publishing,
    :max_publishing,
    :body_ms
  ]
  @derive {Inspect, only: [:connection, :polls, :max_publishing]}
  defstruct @enforce_keys

  @typedoc """
  The configuration; the prefix of the user's inbox (`Ehos.BusProxy.Config.inbox_prefix/1`); the
  connection's registered name; the polls' registry; an `:atomics` counter
  of the publishes being served, and how many may be served at once; how long a request's body may
  take to arrive, in milliseconds.
  """
  @type t :: %__MODULE__{
          config: Config.t(),
          inbox_prefix: String.t(),
          connection: atom(),
          polls: atom(),
          publishing: :atomics.atomics_ref(),
          max_publishing: pos_integer(),
          body_ms: pos_integer()
        }

  @typedoc """
  A refusal: the HTTP status, a reason the adapter may read, and a message a person reads. A status
  of 4xx is an error a new try does not correct, 503 one it does (D-210).
  """
  @type refusal :: {:refused, 400..599, String.t(), String.t()}

  # The longest a name a client sent is shown in a refusal.
  @shown_bytes 255

  @doc """
  `text`, a name a client sent, as a refusal shows it: whole up to #{@shown_bytes} bytes, and its first
  64 bytes, marked as cut, past that, so a refusal never echoes a long body.
  """
  @spec shown(String.t()) :: String.t()
  def shown(text) when byte_size(text) <= @shown_bytes, do: text
  def shown(text), do: String.byte_slice(text, 0, 64) <> "…"
end

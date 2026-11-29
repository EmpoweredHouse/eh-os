defmodule Ehos.BusProxy.Proxy do
  @moduledoc """
  What each request to a bus proxy is served with: its configuration, the name of its NATS
  connection, the registry that holds the polls in progress, and the count of publishes in
  progress with its bound. It holds no credential: the user's seed stays in the configuration's
  function, which neither inspection nor a crash report shows.
  """

  alias Ehos.BusProxy.Config

  @enforce_keys [:config, :connection, :polls, :publishing, :max_publishing]
  @derive {Inspect, only: [:connection, :polls, :max_publishing]}
  defstruct @enforce_keys

  @typedoc """
  The configuration; the connection's registered name; the polls' registry; an `:atomics` counter
  of the publishes being served, and how many may be served at once.
  """
  @type t :: %__MODULE__{
          config: Config.t(),
          connection: atom(),
          polls: atom(),
          publishing: :atomics.atomics_ref(),
          max_publishing: pos_integer()
        }

  @typedoc """
  A refusal: the HTTP status, a reason the adapter may read, and a message a person reads. A status
  of 4xx is an error a new try does not correct, 503 one it does (D-210).
  """
  @type refusal :: {:refused, 400..599, String.t(), String.t()}
end

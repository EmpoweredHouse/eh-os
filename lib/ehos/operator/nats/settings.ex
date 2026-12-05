defmodule Ehos.Operator.Nats.Settings do
  @moduledoc """
  Where the operator reaches NATS, and the limits of the accounts it makes there (D-206), from the
  chart's variables. `EHOS_NATS_URL` is `tls://<host>:<port>` when the installation runs events,
  and unset when it does not; the others are then required:

    * `EHOS_NATS_STORE_BYTES` — what JetStream may store on the server's volume, which every
      account's storage together must fit;
    * `EHOS_NATS_STREAM_MAX_BYTES` — the most one stream may hold;
    * `EHOS_NATS_STREAM_MAX_AGE_HOURS` — how long a stream keeps a message;
    * `EHOS_NATS_PRODUCTION_STREAMS`, `EHOS_NATS_PRODUCTION_CONSUMERS` — how many streams and
      consumers a production environment's account may have, consumers no more than an
      environment's status records (`Ehos.Operator.Nats.Delivery.recorded/0`);
    * `EHOS_NATS_EPHEMERAL_STREAMS`, `EHOS_NATS_EPHEMERAL_CONSUMERS` — the same for an ephemeral
      environment's.

  An account's storage is its streams times the most one stream may hold, so a full account still
  discards its oldest (D-206's first sum).
  """

  alias Ehos.Operator.Nats.{Delivery, Parking}

  @enforce_keys [:host, :port, :store_bytes, :stream_max_bytes, :stream_max_age, :accounts]
  defstruct @enforce_keys

  @typedoc "How many streams and consumers an account of one type of environment may have."
  @type account :: %{streams: pos_integer(), consumers: pos_integer()}

  @typedoc """
  The server's name, which its certificate names, and its client port; what JetStream may store;
  the most one stream may hold, and for how many seconds; and an account's limits for each type of
  environment.
  """
  @type t :: %__MODULE__{
          host: String.t(),
          port: pos_integer(),
          store_bytes: pos_integer(),
          stream_max_bytes: pos_integer(),
          stream_max_age: pos_integer(),
          accounts: %{String.t() => account()}
        }

  @counts [
    {"production", :streams, "EHOS_NATS_PRODUCTION_STREAMS"},
    {"production", :consumers, "EHOS_NATS_PRODUCTION_CONSUMERS"},
    {"ephemeral", :streams, "EHOS_NATS_EPHEMERAL_STREAMS"},
    {"ephemeral", :consumers, "EHOS_NATS_EPHEMERAL_CONSUMERS"}
  ]

  @doc """
  The settings in `env`, the process environment as a map: `{:ok, nil}` without `EHOS_NATS_URL`,
  and an error naming the variable, never its value, for one that is missing or cannot be read,
  or for limits under which one ephemeral environment's account would not fit the store.
  """
  @spec from_env(%{optional(String.t()) => String.t()}) :: {:ok, t() | nil} | {:error, String.t()}
  def from_env(env) do
    case Map.get(env, "EHOS_NATS_URL") do
      nil -> {:ok, nil}
      "" -> {:ok, nil}
      url -> settings(env, URI.parse(url))
    end
  end

  @doc "The JetStream limits of an account of an environment of `type`, `production` or `ephemeral`."
  @spec limits(t(), String.t()) :: %{
          storage: pos_integer(),
          streams: pos_integer(),
          consumers: pos_integer(),
          stream_max_bytes: pos_integer()
        }
  def limits(%__MODULE__{} = settings, type) do
    %{streams: streams, consumers: consumers} = Map.fetch!(settings.accounts, type)

    # D-216: two streams more, which park what a subscriber did not take.
    %{
      storage: streams * settings.stream_max_bytes + Parking.storage(settings.stream_max_bytes),
      streams: streams + length(Parking.streams()),
      consumers: consumers,
      stream_max_bytes: settings.stream_max_bytes
    }
  end

  defp settings(env, uri) do
    with {:ok, host, port} <- address(uri),
         {:ok, store} <- positive(env, "EHOS_NATS_STORE_BYTES"),
         {:ok, stream} <- positive(env, "EHOS_NATS_STREAM_MAX_BYTES"),
         {:ok, hours} <- positive(env, "EHOS_NATS_STREAM_MAX_AGE_HOURS"),
         {:ok, accounts} <- accounts(env) do
      fits(%__MODULE__{
        host: host,
        port: port,
        store_bytes: store,
        stream_max_bytes: stream,
        stream_max_age: hours * 3600,
        accounts: accounts
      })
    end
  end

  defp address(%URI{scheme: "tls", host: host, port: port, path: nil, userinfo: nil, query: nil})
       when is_binary(host) and host != "" and is_integer(port) and port in 1..65_535,
       do: {:ok, host, port}

  defp address(_uri),
    do: {:error, "EHOS_NATS_URL must be tls://<host>:<port>, the NATS server the chart installs"}

  defp accounts(env) do
    Enum.reduce_while(@counts, {:ok, %{}}, fn {type, field, variable}, {:ok, accounts} ->
      case count(env, field, variable) do
        {:ok, count} -> {:cont, {:ok, put_in(accounts, [Access.key(type, %{}), field], count)}}
        error -> {:halt, error}
      end
    end)
  end

  # An environment's status records each consumer of its account, up to a number.
  defp count(env, :consumers, variable) do
    with {:ok, count} <- positive(env, variable) do
      if count <= Delivery.recorded(),
        do: {:ok, count},
        else:
          {:error,
           "#{variable} must be at most #{Delivery.recorded()}, the consumers an environment's status records"}
    end
  end

  defp count(env, _field, variable), do: positive(env, variable)

  defp positive(env, variable) do
    with value when is_binary(value) <- Map.get(env, variable),
         {count, ""} when count > 0 <- Integer.parse(value) do
      {:ok, count}
    else
      _ -> {:error, "#{variable} must be a whole number above 0"}
    end
  end

  # D-206's second sum: an installation where not even one ephemeral environment's account fits the
  # store would refuse every one of them.
  defp fits(settings) do
    if limits(settings, "ephemeral").storage <= settings.store_bytes,
      do: {:ok, settings},
      else:
        {:error,
         "EHOS_NATS_EPHEMERAL_STREAMS plus one, times EHOS_NATS_STREAM_MAX_BYTES, plus 4 MiB, must fit " <>
           "EHOS_NATS_STORE_BYTES: one ephemeral environment's account must fit the server's store"}
  end
end

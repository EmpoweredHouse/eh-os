defmodule Ehos.BusProxy.Config do
  @moduledoc """
  What one bus proxy may do, as the operator writes it for an application in an environment
  (D-206): where NATS is and the user the proxy connects as, the names the application may publish
  with the field names approved for each, and the durable consumers it may fetch from.

  The document is a JSON object:

      {
        "application": "billing",
        "environment": "production",
        "nats": {"url": "tls://ehos-nats.ehos-system.svc:4222", "ca": "-----BEGIN CERTIFICATE-----…",
                 "jwt": "eyJ…", "seed": "SU…"},
        "publishes": [{"name": "billing.invoice_issued.v1", "fields": ["invoice_id", "total"]}],
        "consumers": [{"consumer": "billing.ledger:inbox:refunds", "name": "office.refund_paid.v1",
                       "stream": "office", "durable": "billing_soffice_d…"}]
      }

  A name listed twice holds the fields of both, as during a rollout the operator writes the union of
  the old and the new version's. The user's seed is kept in a function, and neither it nor the JWT
  shows when the configuration is inspected, so neither reaches a log through a crash. The JWT,
  which alone signs no connection, is a plain value in the connection's start options, as gnat
  takes it.
  """

  @enforce_keys [
    :application,
    :environment,
    :host,
    :port,
    :ca,
    :jwt,
    :seed,
    :publishes,
    :consumers
  ]
  @derive {Inspect, except: [:jwt, :seed]}
  defstruct @enforce_keys

  @typedoc "A durable consumer the proxy fetches from: its stream and its NATS name."
  @type durable :: %{stream: String.t(), durable: String.t()}

  @typedoc """
  The application and the environment; NATS's host and port, and its CA's certificate in DER; the
  user's JWT and a function that answers its seed; each name the application may publish with its
  approved field names; and each engine consumer and name it may fetch, with its durable consumer.
  """
  @type t :: %__MODULE__{
          application: String.t(),
          environment: String.t(),
          host: String.t(),
          port: :inet.port_number(),
          ca: binary(),
          jwt: String.t(),
          seed: (-> String.t()),
          publishes: %{String.t() => MapSet.t(String.t())},
          consumers: %{{String.t(), String.t()} => durable()}
        }

  # A NATS subject with no wildcard: dot-separated tokens of letters, digits, `_` and `-`.
  @subject ~r/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*\z/
  # A stream's or a durable consumer's name: one such token, so a subject built from it cannot
  # reach past the consumer it names.
  @token ~r/\A[A-Za-z0-9_-]+\z/

  @doc """
  The configuration `json`, the document's text, holds, or why it cannot be read. The message names
  the key at fault, never a value.
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(json) do
    with {:ok, %{} = document} <- decoded(json),
         {:ok, owner} <- owner(document),
         {:ok, nats} <- nats(document["nats"]),
         {:ok, publishes} <- publishes(document["publishes"]),
         {:ok, consumers} <- consumers(document["consumers"]) do
      {:ok,
       struct!(
         __MODULE__,
         owner |> Map.merge(nats) |> Map.merge(%{publishes: publishes, consumers: consumers})
       )}
    end
  end

  @doc """
  The prefix of every subject the proxy's user takes replies on: `_INBOX.`, the user's public key
  and a dot, as the operator grants it.
  """
  @spec inbox_prefix(t()) :: String.t()
  def inbox_prefix(%__MODULE__{seed: seed}) do
    {:ok, keypair} = NKEYS.Keypair.from_seed(seed.())
    "_INBOX." <> NKEYS.Keypair.public_key(keypair) <> "."
  end

  defp decoded(json) do
    case Jason.decode(json) do
      {:ok, %{} = document} -> {:ok, document}
      _other -> {:error, "the configuration is not a JSON object"}
    end
  end

  defp owner(%{"application" => application, "environment" => environment})
       when is_binary(application) and application != "" and is_binary(environment) and
              environment != "",
       do: {:ok, %{application: application, environment: environment}}

  defp owner(_document),
    do: {:error, "the configuration names no application or no environment"}

  defp nats(%{"url" => url, "ca" => ca, "jwt" => jwt, "seed" => seed})
       when is_binary(url) and is_binary(ca) and is_binary(jwt) and is_binary(seed) do
    with {:ok, host, port} <- address(URI.parse(url)),
         {:ok, der} <- certificate(ca),
         :ok <- user_seed(seed) do
      {:ok, %{host: host, port: port, ca: der, jwt: jwt, seed: fn -> seed end}}
    end
  end

  defp nats(_nats), do: {:error, "nats must hold url, ca, jwt and seed, each a string"}

  defp address(%URI{scheme: "tls", host: host, port: port})
       when is_binary(host) and host != "" and is_integer(port),
       do: {:ok, host, port}

  defp address(_uri), do: {:error, "nats.url is not tls://<host>:<port>"}

  defp certificate(pem) do
    case :public_key.pem_decode(pem) do
      [{:Certificate, der, :not_encrypted} | _rest] -> {:ok, der}
      _other -> {:error, "nats.ca holds no certificate"}
    end
  end

  defp user_seed("SU" <> _rest = seed) do
    case NKEYS.Keypair.from_seed(seed) do
      {:ok, _keypair} -> :ok
      {:error, _reason} -> {:error, "nats.seed is not a user's seed"}
    end
  end

  defp user_seed(_seed), do: {:error, "nats.seed is not a user's seed"}

  defp publishes(nil), do: {:ok, %{}}

  defp publishes(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn publication, {:ok, taken} ->
      case publication(publication) do
        {:ok, name, fields} ->
          {:cont, {:ok, Map.update(taken, name, fields, &MapSet.union(&1, fields))}}

        {:error, message} ->
          {:halt, {:error, message}}
      end
    end)
  end

  defp publishes(_other), do: {:error, "publishes is not a list"}

  defp publication(%{"name" => name, "fields" => fields})
       when is_binary(name) and is_list(fields) do
    if subject?(name) and Enum.all?(fields, &(is_binary(&1) and &1 != "")),
      do: {:ok, name, MapSet.new(fields)},
      else: {:error, "a publication's name is not a subject, or a field is not a name"}
  end

  defp publication(_other),
    do: {:error, "each publication must hold a name and a list of fields"}

  defp consumers(nil), do: {:ok, %{}}

  defp consumers(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn consumer, {:ok, taken} ->
      case consumer(consumer) do
        {:ok, key, durable} -> {:cont, {:ok, Map.put(taken, key, durable)}}
        {:error, message} -> {:halt, {:error, message}}
      end
    end)
  end

  defp consumers(_other), do: {:error, "consumers is not a list"}

  defp consumer(%{
         "consumer" => consumer,
         "name" => name,
         "stream" => stream,
         "durable" => durable
       })
       when is_binary(consumer) and consumer != "" and is_binary(name) and is_binary(stream) and
              is_binary(durable) do
    if subject?(name) and token?(stream) and token?(durable),
      do: {:ok, {consumer, name}, %{stream: stream, durable: durable}},
      else:
        {:error, "a consumer's name is not a subject, or its stream or durable is not a token"}
  end

  defp consumer(_other),
    do: {:error, "each consumer must hold consumer, name, stream and durable, each a string"}

  defp subject?(name), do: Regex.match?(@subject, name)

  @doc "Whether `text` is one token of a NATS subject: letters, digits, `_` and `-`, no wildcard."
  @spec token?(String.t()) :: boolean()
  def token?(text), do: Regex.match?(@token, text)
end

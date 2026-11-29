defmodule Ehos.Gateway.Settings do
  @moduledoc """
  What the chart gives the data gateway (D-149, D-179), read from `EHOS_GATEWAY`, a JSON object,
  and the pod's name, `POD_NAME`:

    * `governance` — the governance plane's internal listener, `https://<host>:<port>`;
    * `governanceCa` — the file of the CA that certified that listener;
    * `tokenFile` — the projected service-account token the gateway presents there;
    * `certificate` — the directory of the gateway's own certificate for `data.<host>`
      (`tls.crt`, `tls.key`);
    * `relay` — the data relay's host, through which the gateway reaches every instance (D-194);
    * optionally `relayPort` (5433), `port` (8443), `healthPort` (4001), `maxTunnels` (500, at most 2000), the most
      tunnels the replica holds at once, and `connectionsPerClient` (20), the most connections one
      source address holds. Every tunnel is one entry of each check, whose body the governance
      plane takes up to 512 KB.
  """

  @enforce_keys [:governance, :governance_ca, :token_file, :certificate, :relay, :replica]
  defstruct [
    :governance,
    :governance_ca,
    :token_file,
    :certificate,
    :relay,
    :replica,
    :relay_port,
    :port,
    :health_port,
    :max_tunnels,
    :connections_per_client
  ]

  @type t :: %__MODULE__{
          governance: String.t(),
          governance_ca: Path.t(),
          token_file: Path.t(),
          certificate: Path.t(),
          relay: String.t(),
          replica: String.t(),
          relay_port: :inet.port_number(),
          port: :inet.port_number(),
          health_port: :inet.port_number(),
          max_tunnels: pos_integer(),
          connections_per_client: pos_integer()
        }

  @doc """
  The settings `env` gives, or why they cannot be read; nothing here reads a file, which the
  gateway does when it uses one.
  """
  @spec from_env(%{String.t() => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, given} <- decoded(env["EHOS_GATEWAY"]),
         {:ok, replica} <- replica(env["POD_NAME"]) do
      settings(given, replica)
    end
  end

  defp decoded(nil), do: {:error, "EHOS_GATEWAY is not set"}

  defp decoded(value) do
    case Jason.decode(value) do
      {:ok, %{} = given} -> {:ok, given}
      _other -> {:error, "EHOS_GATEWAY is not a JSON object"}
    end
  end

  defp replica(name) when is_binary(name) and byte_size(name) in 1..253//1, do: {:ok, name}
  defp replica(_name), do: {:error, "POD_NAME is not set"}

  defp settings(
         %{
           "governance" => "https://" <> _ = governance,
           "governanceCa" => governance_ca,
           "tokenFile" => token_file,
           "certificate" => certificate,
           "relay" => relay
         } = given,
         replica
       )
       when is_binary(governance_ca) and is_binary(token_file) and is_binary(certificate) and
              is_binary(relay) and relay != "" do
    settings = %__MODULE__{
      governance: governance,
      governance_ca: governance_ca,
      token_file: token_file,
      certificate: certificate,
      relay: relay,
      replica: replica,
      relay_port: Map.get(given, "relayPort", 5433),
      port: Map.get(given, "port", 8443),
      health_port: Map.get(given, "healthPort", 4001),
      max_tunnels: Map.get(given, "maxTunnels", 500),
      connections_per_client: Map.get(given, "connectionsPerClient", 20)
    }

    if valid?(settings),
      do: {:ok, settings},
      else:
        {:error,
         "EHOS_GATEWAY: port, healthPort and relayPort are ports, maxTunnels 1 to 2000, connectionsPerClient 1 to 1000"}
  end

  defp settings(_given, _replica) do
    {:error,
     "EHOS_GATEWAY needs governance (an https:// URL), governanceCa, tokenFile, certificate and relay"}
  end

  defp valid?(settings) do
    port?(settings.port) and port?(settings.health_port) and port?(settings.relay_port) and
      in?(settings.max_tunnels, 1..2_000) and in?(settings.connections_per_client, 1..1_000)
  end

  defp port?(value), do: in?(value, 1..65_535)
  defp in?(value, range), do: is_integer(value) and value in range
end

defmodule Ehos.Relay.Settings do
  @moduledoc """
  What the chart gives the data relay (D-194), read from `EHOS_RELAY`, a JSON object:

    * `instances` — the host names the relay connects to, each instance's read-write Service
      (`<instance>-rw.<data namespace>.svc`), at least one;
    * optionally `port` (5433), where the relay listens, `healthPort` (4001), where its probes
      are answered, `instancePort` (5432), the one port it connects to, and `maxConnections`
      (1000, at most 100 000), the most connections it holds at once.
  """

  @enforce_keys [:instances]
  defstruct [:instances, :port, :health_port, :instance_port, :max_connections]

  @type t :: %__MODULE__{
          instances: [String.t(), ...],
          port: :inet.port_number(),
          health_port: :inet.port_number(),
          instance_port: :inet.port_number(),
          max_connections: pos_integer()
        }

  @doc """
  The settings `env` gives, or why they cannot be read.

      iex> Ehos.Relay.Settings.from_env(%{"EHOS_RELAY" => ~s({"instances": ["shared-rw.ehos-data.svc"]})})
      {:ok, %Ehos.Relay.Settings{instances: ["shared-rw.ehos-data.svc"], port: 5433, health_port: 4001, instance_port: 5432, max_connections: 1000}}
  """
  @spec from_env(%{String.t() => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, given} <- decoded(env["EHOS_RELAY"]) do
      settings(given)
    end
  end

  defp decoded(nil), do: {:error, "EHOS_RELAY is not set"}

  defp decoded(value) do
    case Jason.decode(value) do
      {:ok, %{} = given} -> {:ok, given}
      _other -> {:error, "EHOS_RELAY is not a JSON object"}
    end
  end

  defp settings(%{"instances" => [_ | _] = instances} = given) do
    settings = %__MODULE__{
      instances: instances,
      port: Map.get(given, "port", 5433),
      health_port: Map.get(given, "healthPort", 4001),
      instance_port: Map.get(given, "instancePort", 5432),
      max_connections: Map.get(given, "maxConnections", 1_000)
    }

    if valid?(settings),
      do: {:ok, settings},
      else:
        {:error,
         "EHOS_RELAY: instances are host names, port, healthPort and instancePort are ports, maxConnections 1 to 100000"}
  end

  defp settings(_given), do: {:error, "EHOS_RELAY needs instances, a list of host names"}

  defp valid?(settings) do
    Enum.all?(settings.instances, &host?/1) and port?(settings.port) and
      port?(settings.health_port) and port?(settings.instance_port) and
      in?(settings.max_connections, 1..100_000)
  end

  # Lower-case DNS labels of at most 63 bytes, dot-separated, and nothing else: no port, scheme or
  # space, which would fail at each connection instead of at start.
  defp host?(value),
    do:
      is_binary(value) and byte_size(value) in 1..253//1 and
        Regex.match?(
          ~r/\A[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*\z/,
          value
        )

  defp port?(value), do: in?(value, 1..65_535)
  defp in?(value, range), do: is_integer(value) and value in range
end

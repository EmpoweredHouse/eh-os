defmodule Ehos.Operator.Nats.Settings do
  @moduledoc """
  Where the operator reaches NATS (D-206), from the chart's `EHOS_NATS_URL`: `tls://<host>:<port>`
  when the installation runs events, unset when it does not.
  """

  @enforce_keys [:host, :port]
  defstruct @enforce_keys

  @typedoc "The server's name, which its certificate names, and its client port."
  @type t :: %__MODULE__{host: String.t(), port: pos_integer()}

  @doc """
  The settings in `env`, the process environment as a map: `{:ok, nil}` without `EHOS_NATS_URL`,
  and an error naming the variable, never its value, for one that is not a `tls://` address with a
  host and a port.
  """
  @spec from_env(%{optional(String.t()) => String.t()}) :: {:ok, t() | nil} | {:error, String.t()}
  def from_env(env) do
    case Map.get(env, "EHOS_NATS_URL") do
      nil -> {:ok, nil}
      "" -> {:ok, nil}
      url -> parse(URI.parse(url))
    end
  end

  defp parse(%URI{scheme: "tls", host: host, port: port, path: nil, userinfo: nil, query: nil})
       when is_binary(host) and host != "" and is_integer(port) and port in 1..65_535,
       do: {:ok, %__MODULE__{host: host, port: port}}

  defp parse(_uri),
    do: {:error, "EHOS_NATS_URL must be tls://<host>:<port>, the NATS server the chart installs"}
end

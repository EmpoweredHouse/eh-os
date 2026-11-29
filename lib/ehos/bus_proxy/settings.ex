defmodule Ehos.BusProxy.Settings do
  @moduledoc """
  What a bus proxy is started with (D-206), from its process environment:

    * `EHOS_BUS_PROXY_CONFIG` — the path of the configuration the operator writes, read once at
      start (`Ehos.BusProxy.Config`): a change of it is a new pod;
    * optionally `EHOS_BUS_PROXY_PORT` (8080), where the proxy serves its application and its
      probes.
  """

  alias Ehos.BusProxy.Config

  @enforce_keys [:port, :config]
  defstruct @enforce_keys

  @type t :: %__MODULE__{port: :inet.port_number(), config: Config.t()}

  @default_port 8080

  @doc """
  The settings `env`, the process environment as a map, gives, or why they cannot be read; the
  message names the variable or the key at fault, never a value.
  """
  @spec from_env(%{optional(String.t()) => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, port} <- port(env["EHOS_BUS_PROXY_PORT"]),
         {:ok, json} <- read(env["EHOS_BUS_PROXY_CONFIG"]),
         {:ok, config} <- Config.parse(json) do
      {:ok, %__MODULE__{port: port, config: config}}
    end
  end

  defp port(nil), do: {:ok, @default_port}
  defp port(""), do: {:ok, @default_port}

  defp port(value) do
    case Integer.parse(value) do
      {port, ""} when port in 1..65_535 -> {:ok, port}
      _other -> {:error, "EHOS_BUS_PROXY_PORT is not a port"}
    end
  end

  defp read(nil), do: {:error, "EHOS_BUS_PROXY_CONFIG is not set"}
  defp read(""), do: {:error, "EHOS_BUS_PROXY_CONFIG is not set"}

  # The path is the pod's own variable, which the operator writes; no request names it.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, json} -> {:ok, json}
      {:error, _reason} -> {:error, "the file EHOS_BUS_PROXY_CONFIG names cannot be read"}
    end
  end
end

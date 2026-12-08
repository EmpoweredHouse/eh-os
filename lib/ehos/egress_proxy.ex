defmodule Ehos.EgressProxy do
  @moduledoc """
  The egress proxy through which the governance plane reaches the internet (D-125): its address,
  which `config/runtime.exs` reads once from `EHOS_EGRESS_PROXY`, and the request options that
  send a fetch through it, a `CONNECT` tunnel inside which TLS is still verified against the
  host's name. GitHub's keys and an AI assistant's client document go through it alike; each
  process that fetches takes the proxy as a start option, this configuration its default.
  """

  use Boundary

  @tunnel_timeout_ms 5_000

  @typedoc "The proxy's host and port, as the chart names it."
  @type t :: {host :: String.t(), port :: 1..65_535}

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `proxy:`, the host and port `EHOS_EGRESS_PROXY` names, or `nil`
  where the chart runs no proxy. Raises `ArgumentError` when it is not `host:port`, without the
  value, so the node does not start without the proxy it was given.

      iex> Ehos.EgressProxy.from_env!(%{})
      [proxy: nil]
      iex> Ehos.EgressProxy.from_env!(%{"EHOS_EGRESS_PROXY" => "proxy.example:3128"})
      [proxy: {"proxy.example", 3128}]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [proxy: t() | nil]
  def from_env!(env), do: [proxy: parse!(env["EHOS_EGRESS_PROXY"])]

  defp parse!(nil), do: nil

  defp parse!(address) do
    with [host, port] <- String.split(address, ":"),
         true <- Regex.match?(~r/\A[a-z0-9.-]+\z/i, host),
         true <- Regex.match?(~r/\A[0-9]{1,5}\z/, port),
         {port, ""} when port in 1..65_535 <- Integer.parse(port) do
      {host, port}
    else
      _not_an_address -> raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port"
    end
  end

  @doc "The proxy this node was configured with, the default of each process that fetches."
  @spec configured() :: t() | nil
  def configured, do: :ehos |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:proxy)

  @doc """
  The request options that send a fetch through `proxy`, for Req's `connect_options`; none where
  there is no proxy.

      iex> Ehos.EgressProxy.request_options(nil)
      []
  """
  @spec request_options(t() | nil) :: keyword()
  def request_options(nil), do: []

  def request_options({host, port}),
    do: [
      connect_options: [
        proxy:
          {:http, host, port,
           [transport_opts: [timeout: @tunnel_timeout_ms], tunnel_timeout: @tunnel_timeout_ms]}
      ]
    ]
end

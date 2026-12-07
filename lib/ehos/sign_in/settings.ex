defmodule Ehos.SignIn.Settings do
  @moduledoc """
  The installation's sign-in settings, as `config/runtime.exs` sets them from
  `Ehos.SignIn.Client.from_env!/1`: how long a workload's sign-in lasts (D-113), how long an
  assistant's does, whether the built-in `mcp-inspector` client is on, which hosts an assistant's
  client may be listed on (D-214), the egress proxy its document is fetched through (D-125), and
  whether the installation runs the MCP server at all.

  A test that needs other limits stubs them of `Ehos.SignIn.SettingsMock`; `Ehos.DataCase` stubs
  it with `Ehos.SignIn.SettingsImpl` for the rest (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.SignIn.Settings, impl: …`.
  """

  @doc """
  A workload's sign-in limits, in seconds: `absolute` from the person's sign-in at EHOS, and
  `idle`, how long a refresh token lives unused.
  """
  @callback workload_limits() :: %{absolute: pos_integer(), idle: pos_integer()}

  @doc """
  An assistant's sign-in limits, in seconds (D-214): `absolute` from the person's sign-in at EHOS,
  and `idle`, how long a refresh token lives unused.
  """
  @callback assistant_limits() :: %{absolute: pos_integer(), idle: pos_integer()}

  @doc "Whether the installation turns the built-in `mcp-inspector` client on (D-214)."
  @callback mcp_inspector?() :: boolean()

  @doc """
  The hosts the chart names for AI assistants' clients (D-214): a URL may be listed only on one of
  them, since the egress proxy reaches no other.
  """
  @callback assistant_client_hosts() :: [String.t()]

  @doc """
  The egress proxy the governance plane reaches the internet through (D-125), `host:port`, or
  `nil` where the chart runs none.
  """
  @callback egress_proxy() :: String.t() | nil

  @doc """
  Whether the installation runs the MCP server (D-214), as the chart's `mcp.enabled` says: without
  it an assistant has no address to call.
  """
  @callback mcp_server?() :: boolean()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.SignIn.SettingsImpl do
  @moduledoc "The sign-in settings `config/runtime.exs` set, from `config :ehos, Ehos.SignIn.Client`."

  @behaviour Ehos.SignIn.Settings

  @impl true
  def workload_limits, do: setting(:workload_limits)

  @impl true
  def assistant_limits, do: setting(:assistant_limits)

  @impl true
  def mcp_inspector?, do: setting(:mcp_inspector)

  @impl true
  def assistant_client_hosts, do: setting(:assistant_client_hosts)

  @impl true
  def egress_proxy, do: setting(:egress_proxy)

  @impl true
  def mcp_server?, do: setting(:mcp_server)

  defp setting(key),
    do: :ehos |> Application.fetch_env!(Ehos.SignIn.Client) |> Keyword.fetch!(key)
end

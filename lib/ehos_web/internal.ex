defmodule EhosWeb.Internal do
  @moduledoc """
  The governance plane's internal listener, which serves the data gateway's two calls, the `mcp`
  role's two and the `ei` role's, and nothing of the console or the API (D-149, D-214, D-EI):
  resolving a tunnel and checking the tunnels open; exchanging a person's assistant token and
  reading their view; deciding what a recipient of the `ei` role reads.

  It listens on a port of its own over TLS 1.3, with a certificate from a CA the chart makes,
  which the gateway verifies; at most so many connections at once; and runs each caller's calls on
  a pool of EHOS's database of its own (`Ehos.DataAccess.GatewayPool`, `Ehos.SignIn.AssistantPool`,
  `Ehos.EiReads.Pool`), so none takes the console's connections, nor one caller's traffic
  another's. A request
  is a caller's when its projected service-account token says so (`EhosWeb.Internal.Router`).
  """

  @typedoc "What the chart gives the internal listener."
  @type settings :: %{
          port: :inet.port_number(),
          directory: Path.t(),
          audience: String.t(),
          account: String.t(),
          pool_size: pos_integer(),
          connections: pos_integer(),
          mcp_account: String.t() | nil,
          mcp_pool_size: pos_integer(),
          ei_account: String.t() | nil,
          ei_pool_size: pos_integer()
        }

  @pool Ehos.DataAccess.GatewayPool
  @mcp_pool Ehos.SignIn.AssistantPool
  @ei_pool Ehos.EiReads.Pool
  @certificate EhosWeb.Internal.Certificate
  @ending Ehos.DataAccess.GatewayEnding

  @doc """
  The settings `EHOS_INTERNAL_LISTENER` gives, a JSON object: `port`, the certificate's
  `directory` (`tls.crt`, `tls.key`), the token's `audience` and the gateway's service account as
  `account` (`system:serviceaccount:<namespace>:<name>`), and optionally `poolSize` (3),
  `connections` (32), the `mcp` role's service account as `mcpAccount`, none unless given, and its
  pool's size as `mcpPoolSize` (3), and the `ei` role's as `eiAccount` and `eiPoolSize` (3) the
  same way. `nil` when unset: no listener starts. Raises `ArgumentError` on anything it
  cannot read, so the governance plane does not start on it.
  """
  @spec from_env!(%{String.t() => String.t()}) :: settings() | nil
  def from_env!(env) do
    case env["EHOS_INTERNAL_LISTENER"] do
      value when value in [nil, ""] -> nil
      value -> value |> Jason.decode() |> settings!()
    end
  end

  defp settings!(
         {:ok,
          %{
            "port" => port,
            "directory" => directory,
            "audience" => audience,
            "account" => account
          } =
            given}
       )
       when is_integer(port) and port in 1..65_535 and is_binary(directory) and
              is_binary(audience) and is_binary(account) do
    %{
      port: port,
      directory: directory,
      audience: audience,
      account: account,
      pool_size: Map.get(given, "poolSize", 3),
      connections: Map.get(given, "connections", 32),
      mcp_account: Map.get(given, "mcpAccount"),
      mcp_pool_size: Map.get(given, "mcpPoolSize", 3),
      ei_account: Map.get(given, "eiAccount"),
      ei_pool_size: Map.get(given, "eiPoolSize", 3)
    }
    |> bounded!()
  end

  defp settings!(_other) do
    raise ArgumentError,
          "EHOS_INTERNAL_LISTENER must be a JSON object with port, directory, audience and account"
  end

  defp bounded!(settings), do: settings |> sized!() |> callers_apart!()

  defp sized!(settings) do
    unless pool?(settings.pool_size) and pool?(settings.mcp_pool_size) and
             pool?(settings.ei_pool_size) and is_integer(settings.connections) and
             settings.connections in 1..1_000,
           do:
             raise(
               ArgumentError,
               "EHOS_INTERNAL_LISTENER: poolSize, mcpPoolSize and eiPoolSize are 1 to 20, " <>
                 "connections 1 to 1000"
             )

    settings
  end

  defp callers_apart!(settings) do
    # D-214: the mcp role is a caller of its own, never the gateway under a second name.
    unless is_nil(settings.mcp_account) or
             (is_binary(settings.mcp_account) and settings.mcp_account != settings.account),
           do:
             raise(
               ArgumentError,
               "EHOS_INTERNAL_LISTENER: mcpAccount is a service account other than account"
             )

    # D-EI: so is the ei role, apart from both.
    unless is_nil(settings.ei_account) or
             (is_binary(settings.ei_account) and
                settings.ei_account not in [settings.account, settings.mcp_account]),
           do:
             raise(
               ArgumentError,
               "EHOS_INTERNAL_LISTENER: eiAccount is a service account other than account and " <>
                 "mcpAccount"
             )

    settings
  end

  defp pool?(size), do: is_integer(size) and size in 1..20

  @doc """
  The processes the internal listener needs, in the order they start: the gateway's database
  pool, the `mcp` role's and the `ei` role's when the settings name their accounts, the
  supervisor of the ends it decides, the cache of the callers' tokens, its certificate's keeper,
  and the listener. None without settings.
  """
  @spec children(settings() | nil) :: [Supervisor.child_spec()]
  def children(nil), do: []

  def children(settings) do
    [
      # Each query and each wait for a connection ends well before the gateway's call does.
      Supervisor.child_spec(
        {Ehos.Repo,
         name: @pool,
         pool_size: settings.pool_size,
         timeout: 4_000,
         queue_target: 500,
         queue_interval: 2_000},
        id: @pool
      )
    ] ++
      mcp_pool(settings) ++
      ei_pool(settings) ++
      [
        # D-149: what ends a revoked session writes its object, after the gateway has its answer.
        {Task.Supervisor, name: @ending, max_children: 50},
        Ehos.DataAccess.ServiceAccountTokens,
        Supervisor.child_spec(
          {EhosWeb.TLSCertificate, directory: settings.directory, name: @certificate},
          id: @certificate
        ),
        {Bandit, listener_options(settings)}
      ]
  end

  # D-214: the `mcp` role's calls on a pool of their own, bounded as the gateway's.
  defp mcp_pool(%{mcp_account: nil}), do: []

  defp mcp_pool(settings) do
    [
      Supervisor.child_spec(
        {Ehos.Repo,
         name: @mcp_pool,
         pool_size: settings.mcp_pool_size,
         timeout: 4_000,
         queue_target: 500,
         queue_interval: 2_000},
        id: @mcp_pool
      )
    ]
  end

  # D-EI: the `ei` role's calls on a pool of their own, bounded as the others.
  defp ei_pool(%{ei_account: nil}), do: []

  defp ei_pool(settings) do
    [
      Supervisor.child_spec(
        {Ehos.Repo,
         name: @ei_pool,
         pool_size: settings.ei_pool_size,
         timeout: 4_000,
         queue_target: 500,
         queue_interval: 2_000},
        id: @ei_pool
      )
    ]
  end

  @doc """
  The listener's options: HTTPS on `port`, TLS 1.3 alone, at most `connections` connections, the
  router given the pools, the audience and the accounts.
  """
  @spec listener_options(settings()) :: keyword()
  def listener_options(settings) do
    [
      plug:
        {EhosWeb.Internal.Router,
         repo: @pool,
         mcp_repo: @mcp_pool,
         ei_repo: @ei_pool,
         ending: @ending,
         audience: settings.audience,
         account: settings.account,
         mcp_account: settings.mcp_account,
         ei_account: settings.ei_account},
      scheme: :https,
      port: settings.port,
      http_2_options: [enabled: false],
      thousand_island_options: [
        # A bound per acceptor, so one acceptor holds the listener to `connections`.
        num_acceptors: 1,
        num_connections: settings.connections,
        transport_options:
          settings.directory
          |> EhosWeb.TLSCertificate.ssl_options(@certificate)
          # Renegotiation is TLS 1.2's: `:ssl` refuses the option beside TLS 1.3 alone.
          |> Keyword.delete(:client_renegotiation)
          |> Kernel.++(versions: [:"tlsv1.3"])
      ]
    ]
  end
end

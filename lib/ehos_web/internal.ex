defmodule EhosWeb.Internal do
  @moduledoc """
  The governance plane's internal listener, which serves the data gateway's two calls and nothing
  of the console or the API (D-149): resolving a tunnel and checking the tunnels open.

  It listens on a port of its own over TLS 1.3, with a certificate from a CA the chart makes,
  which the gateway verifies; at most so many connections at once; and runs the calls on a pool
  of EHOS's database of its own (`Ehos.DataAccess.GatewayPool`), so the gateway never takes the
  console's connections. A request is the gateway's when its projected service-account token says
  so (`EhosWeb.Internal.Router`).
  """

  @typedoc "What the chart gives the internal listener."
  @type settings :: %{
          port: :inet.port_number(),
          directory: Path.t(),
          audience: String.t(),
          account: String.t(),
          pool_size: pos_integer(),
          connections: pos_integer()
        }

  @pool Ehos.DataAccess.GatewayPool
  @certificate EhosWeb.Internal.Certificate
  @ending Ehos.DataAccess.GatewayEnding

  @doc """
  The settings `EHOS_INTERNAL_LISTENER` gives, a JSON object: `port`, the certificate's
  `directory` (`tls.crt`, `tls.key`), the token's `audience` and the gateway's service account as
  `account` (`system:serviceaccount:<namespace>:<name>`), and optionally `poolSize` (3) and
  `connections` (32). `nil` when unset: no listener starts. Raises `ArgumentError` on anything it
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
    pool_size = Map.get(given, "poolSize", 3)
    connections = Map.get(given, "connections", 32)

    unless is_integer(pool_size) and pool_size in 1..20 and is_integer(connections) and
             connections in 1..1_000,
           do:
             raise(
               ArgumentError,
               "EHOS_INTERNAL_LISTENER: poolSize is 1 to 20, connections 1 to 1000"
             )

    %{
      port: port,
      directory: directory,
      audience: audience,
      account: account,
      pool_size: pool_size,
      connections: connections
    }
  end

  defp settings!(_other) do
    raise ArgumentError,
          "EHOS_INTERNAL_LISTENER must be a JSON object with port, directory, audience and account"
  end

  @doc """
  The processes the internal listener needs, in the order they start: its database pool, the
  supervisor of the ends it decides, the cache of the gateway's tokens, its certificate's keeper, and the listener. None without settings.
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
      ),
      # D-149: what ends a revoked session writes its object, after the gateway has its answer.
      {Task.Supervisor, name: @ending, max_children: 50},
      Ehos.DataAccess.GatewayTokens,
      Supervisor.child_spec(
        {EhosWeb.TLSCertificate, directory: settings.directory, name: @certificate},
        id: @certificate
      ),
      {Bandit, listener_options(settings)}
    ]
  end

  @doc """
  The listener's options: HTTPS on `port`, TLS 1.3 alone, at most `connections` connections, the
  router given the pool, the audience and the account.
  """
  @spec listener_options(settings()) :: keyword()
  def listener_options(settings) do
    [
      plug:
        {EhosWeb.Internal.Router,
         repo: @pool, ending: @ending, audience: settings.audience, account: settings.account},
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

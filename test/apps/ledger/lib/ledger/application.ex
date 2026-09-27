defmodule Ledger.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Ledger.Repo,
      {Oban, Application.fetch_env!(:ledger, Oban)},
      EhOsContract,
      # EHOS's address is certified by the local cluster's CA, mounted from a ConfigMap (D-45).
      # `connect_options` replaces the package's own whole, so its two-second connect timeout is
      # restated here: without it a fetch from an address that never answers holds the key store
      # for Mint's thirty.
      {EhOsContract.Auth,
       req_options: [
         connect_options: [
           timeout: 2_000,
           transport_opts: [cacertfile: Application.fetch_env!(:ledger, :ehos_ca_file)]
         ]
       ]},
      {Bandit, plug: Ledger.Router, port: Application.fetch_env!(:ledger, :port)}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Ledger.Supervisor)
  end
end

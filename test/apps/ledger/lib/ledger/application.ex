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
      {EhOsContract.Auth,
       req_options: [
         connect_options: [
           transport_opts: [cacertfile: Application.fetch_env!(:ledger, :ehos_ca_file)]
         ]
       ]},
      {Bandit, plug: Ledger.Router, port: Application.fetch_env!(:ledger, :port)}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Ledger.Supervisor)
  end
end

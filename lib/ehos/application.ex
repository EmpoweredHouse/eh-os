defmodule Ehos.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application
  use Boundary, top_level?: true, deps: [Ehos, EhosWeb]

  @impl true
  def start(_type, _args) do
    children = [
      EhosWeb.Telemetry,
      Ehos.Repo,
      {DNSCluster, query: Application.get_env(:ehos, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Ehos.PubSub},
      # Start a worker by calling: Ehos.Worker.start_link(arg)
      # {Ehos.Worker, arg},
      # Start to serve requests, typically the last entry
      EhosWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Ehos.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    EhosWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end

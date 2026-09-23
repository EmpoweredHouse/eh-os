defmodule Ehos.Application do
  @moduledoc """
  Starts EHOS in the role this node was configured with (D-26): the governance plane or the
  operator, never both. The role is read in `config/runtime.exs`; see `Ehos.Role`.
  """

  use Application
  use Boundary, top_level?: true, deps: [Ehos, EhosWeb, Ehos.Operator]

  @impl true
  def start(_type, _args) do
    :ehos
    |> Application.fetch_env!(:role)
    |> children()
    |> Supervisor.start_link(strategy: :one_for_one, name: Ehos.Supervisor)
  end

  @doc """
  The processes a node starts in `role`.

  The governance plane owns the database and the web endpoint. The operator starts only its own
  tree, so a node in that role has no database connection and listens on no port.
  """
  @spec children(Ehos.Role.t()) :: [Supervisor.module_spec()]
  def children(:governance) do
    [
      EhosWeb.Telemetry,
      Ehos.Repo,
      {Phoenix.PubSub, name: Ehos.PubSub},
      EhosWeb.Endpoint
    ] ++ health_server()
  end

  def children(:operator), do: [Ehos.Operator]

  # The probes' own listener, on an internal port (see EhosWeb.Health). Off in tests, which call
  # the plug directly.
  defp health_server do
    config = Application.fetch_env!(:ehos, EhosWeb.Health)

    if Keyword.fetch!(config, :server) do
      [{Bandit, plug: EhosWeb.Health, port: Keyword.fetch!(config, :port)}]
    else
      []
    end
  end

  # Tells Phoenix to update the endpoint configuration whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    if Application.fetch_env!(:ehos, :role) == :governance do
      EhosWeb.Endpoint.config_change(changed, removed)
    end

    :ok
  end
end

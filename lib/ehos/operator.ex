defmodule Ehos.Operator do
  @moduledoc """
  The operator role: the supervision tree that turns EHOS's cluster objects into Kubernetes
  resources (D-23, D-26).

  It holds no database connection and serves no HTTP. It shares nothing with the governance plane
  but the definitions of the cluster objects (`Ehos.Cluster`), and it may not call into the rest of
  EHOS: the boundary below makes that a compile error.

  The tree runs `Ehos.Operator.Manager` against the cluster configured under
  `config :ehos, Ehos.Operator`:

    * `conn: :service_account` — the pod's own service account, in the cluster;
    * `conn: {:kubeconfig, path, context}` — a kubeconfig file, in development;
    * `manager: false` — no manager at all, in tests that only need the tree.
  """

  use Boundary, top_level?: true, deps: [Ehos.Cluster]
  use Supervisor

  @doc "Starts the operator's supervision tree."
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    :ehos
    |> Application.get_env(__MODULE__, [])
    |> children()
    |> Supervisor.init(strategy: :one_for_one)
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above.

  The connection is built here, from the pod's service account or a kubeconfig file, so a node
  without those credentials refuses to start and says through what it tried. Nothing here
  contacts the API server: a cluster that cannot be reached shows up later, when the manager
  starts watching.
  """
  @spec children(keyword()) :: [{module(), keyword()}]
  def children(config) do
    if Keyword.get(config, :manager, true) do
      [
        {Ehos.Operator.Manager,
         conn: connect!(Keyword.fetch!(config, :conn)),
         watch_namespace: Keyword.get(config, :watch_namespace, Ehos.Cluster.namespace())}
      ]
    else
      []
    end
  end

  defp connect!(:service_account),
    do: ok!(K8s.Conn.from_service_account(), "the pod's service account (is it in a cluster?)")

  defp connect!({:kubeconfig, path, context}),
    do:
      ok!(K8s.Conn.from_file(Path.expand(path), context: context), "#{path}, context #{context}")

  defp ok!({:ok, conn}, _source), do: conn

  defp ok!({:error, reason}, source),
    do: raise("cannot connect to Kubernetes through #{source}: #{inspect(reason)}")
end

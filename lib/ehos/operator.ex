defmodule Ehos.Operator do
  @moduledoc """
  Starts the operator role: the supervision tree that turns EHOS's cluster objects into Kubernetes
  resources (D-23). The governance plane and the operator are one image started in two roles.

  It holds no database connection and serves no HTTP. It shares nothing with the governance plane
  but the definitions of the cluster objects (`Ehos.Cluster`), and it may not call into the rest of
  EHOS: the boundary below makes that a compile error.

  The tree runs `Ehos.Operator.Taken`, `Ehos.Operator.Passes`, the supervisor of the periodic passes
  that run in a task of their own, `Ehos.Operator.Nats.Floors`, the memory of the acknowledgement
  floors read, then `Ehos.Operator.Manager` against the cluster configured under
  `config :ehos, Ehos.Operator`:

    * `conn: :service_account` — the pod's own service account, in the cluster;
    * `conn: {:kubeconfig, path, context}` — a kubeconfig file, in development;
    * `manager: false` — no manager at all, in tests that only need the tree;
    * `environment:` — what it makes for every environment (`Ehos.Operator.Environment`), read
      from the chart's variables in `config/runtime.exs`;
    * `environment_error:` — why those variables were refused, in production, which stops the
      manager from starting;
    * `nats:` — where NATS is (`Ehos.Operator.Nats.Settings`), when the installation runs events:
      the tree then also runs `Ehos.Operator.Nats` (D-206);
    * `nats_error:` — why that variable was refused, in production, which stops the manager from
      starting too.

  Where the environments' settings name a log collector, the tree also runs
  `Ehos.Operator.CollectorLosses`, which says in the operator's log how many lines the collectors
  dropped (D-238).
  """

  use Boundary, top_level?: true, deps: [Ehos.Cluster, Ehos.ChannelBinding, Ehos.Clock]
  use Supervisor

  alias Ehos.Cluster.Client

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
  without those credentials refuses to start and says through what it tried. So does a node whose
  settings for environments were refused when the configuration was read (`:environment_error`,
  D-55). Nothing here contacts the API server: a cluster that cannot be reached shows up later,
  when the manager starts watching.
  """
  @spec children(keyword()) :: [{module(), keyword()}]
  def children(config) do
    if Keyword.get(config, :manager, true) do
      if message = config[:environment_error], do: raise("cannot start the operator: #{message}")
      if message = config[:nats_error], do: raise("cannot start the operator: #{message}")

      conn = connect!(Keyword.fetch!(config, :conn))
      namespace = Keyword.get(config, :watch_namespace, Ehos.Cluster.namespace())

      [
        # D-65: which objects a pass holds, which the manager's pipeline asks before each pass.
        {Ehos.Operator.Taken, []},
        # D-173: the periodic passes that outlast bonny's wait for them, at most this many at once.
        {Task.Supervisor, name: Ehos.Operator.Passes, max_children: 20},
        # #2300: how far each durable consumer had acknowledged its stream when a pass read it.
        {Ehos.Operator.Nats.Floors, []},
        {Ehos.Operator.Manager, conn: conn, watch_namespace: namespace}
      ] ++
        nats(config[:nats], conn, namespace) ++ collector_losses(config[:environment], conn)
    else
      []
    end
  end

  # D-238: where the installation collects logs, the warnings of the lines its collectors dropped.
  defp collector_losses(%{telemetry: %{} = collector}, conn),
    do: [{Ehos.Operator.CollectorLosses, conn: conn, collector: collector}]

  defp collector_losses(_environment, _conn), do: []

  defp nats(nil, _conn, _namespace), do: []

  defp nats(settings, conn, namespace),
    do: [{Ehos.Operator.Nats, conn: conn, settings: settings, namespace: namespace}]

  defp connect!(connection) do
    case Client.current().connect(connection) do
      {:ok, conn} -> conn
      {:error, message} -> raise message
    end
  end
end

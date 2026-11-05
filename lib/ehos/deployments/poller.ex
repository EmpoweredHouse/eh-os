defmodule Ehos.Deployments.Poller do
  @moduledoc """
  How the governance plane learns its deployments' status (D-65): every `interval` milliseconds,
  one list of the `EhosDeployment` objects in `ehos-system`, compared with the deployments that may
  be in force by `Ehos.Deployments.reconcile/2`, which moves them.

  One runs on each governance node, and none is special: every move is a conditional update, so
  two nodes that see the same status move a deployment once. A list that fails is logged, and a
  comparison that raises restarts the poller, which passes again an interval later: every pass
  compares everything, so nothing a pass missed stays missed.

  Configured with `config :ehos, Ehos.Deployments.Poller`: `enabled` (the governance plane starts
  it when true), `interval` and `pending_after`, how long a pending deployment's writer has before
  the poller writes its objects in its place. That is longer than the writer can take: three calls
  to the cluster of `Ehos.Deployments.Cluster.timeout/0` each.
  """

  use GenServer

  require Logger

  alias Ehos.Deployments
  alias Ehos.Deployments.Cluster

  @defaults [enabled: true, interval: 5_000, pending_after: 30_000]

  @doc "Whether the governance plane starts the poller on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: Keyword.fetch!(config(), :enabled)

  @doc "Starts the poller. `opts` override the configured `interval` and `pending_after`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the poller makes it every interval: the objects listed, then compared. Returns the
  deployments it moved, or the cluster's error.
  """
  @spec pass(keyword()) :: {:ok, [Ehos.Deployments.Deployment.t()]} | {:error, term()}
  def pass(opts \\ []) do
    opts = Keyword.merge(config(), opts)

    listed_at = DateTime.utc_now()

    with {:ok, objects} <- Cluster.current().deployment_objects() do
      moved = Deployments.reconcile(objects, pending_after: Keyword.fetch!(opts, :pending_after))
      # D-100, D-101: and the teardowns the cluster has not caught up with.
      _settled = Ehos.Environments.settle_teardowns(objects, listed_at)
      # #503: and the secrets' values OpenBao did not take the deletion of.
      _purged = Ehos.Secrets.purge_pending()
      # D-99: and the deployments a secret's setting did not move to it.
      _rotated = Deployments.rotate_lagging()
      {:ok, moved}
    end
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(config(), opts)
    {:ok, schedule(opts)}
  end

  @impl true
  def handle_info(:pass, opts) do
    case pass(opts) do
      {:ok, _moved} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "the deployments' objects could not be listed: #{Ehos.Cluster.describe(reason)}"
        )
    end

    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end

  defp config, do: Keyword.merge(@defaults, Application.get_env(:ehos, __MODULE__, []))
end

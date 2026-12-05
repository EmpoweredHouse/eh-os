defmodule Ehos.Deployments.Poller do
  @moduledoc """
  How the governance plane learns its deployments' status (D-65): every `interval` milliseconds,
  one list of the `EhosDeployment` objects in `ehos-system`, compared with the deployments that may
  be in force by `Ehos.Deployments.reconcile/2`, which moves them.

  One runs on each governance node, and none is special: every move is a conditional update, so
  two nodes that see the same status move a deployment once. A list that fails is logged, and a
  comparison that raises restarts the poller, which passes again an interval later: every pass
  compares everything, so nothing a pass missed stays missed.

  While an upgrade rolls out past this release, it passes without doing anything: what it would
  write the newer release decides (`Ehos.Audit.upgrade_in_progress?/0`).

  It takes as start options `interval` (5 seconds) and `pending_after` (30 seconds), how long a
  pending deployment's writer has before the poller writes its objects in its place. That is
  longer than the writer can take: three calls to the cluster of
  `Ehos.Deployments.Cluster.timeout/0` each. Whether a governance node starts it is
  `Ehos.Application`'s setting.
  """

  use GenServer

  require Logger

  alias Ehos.Audit
  alias Ehos.Deployments
  alias Ehos.Deployments.Cluster

  @defaults [interval: 5_000, pending_after: 30_000]

  @doc "Starts the poller. `opts` may give another `interval`, `pending_after` and `name`."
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
    if Audit.upgrade_in_progress?(), do: {:ok, []}, else: compare(Keyword.merge(@defaults, opts))
  end

  defp compare(opts) do
    listed_at = DateTime.utc_now()

    with {:ok, objects} <- Cluster.current().deployment_objects() do
      moved = Deployments.reconcile(objects, pending_after: Keyword.fetch!(opts, :pending_after))
      # D-100, D-101: and the teardowns the cluster has not caught up with.
      _settled = Ehos.Deployments.settle_teardowns(objects, listed_at)
      # #503: and the secrets' values OpenBao did not take the deletion of.
      _purged = Ehos.Secrets.purge_pending()
      # D-99: and the deployments a secret's setting did not move to it.
      _rotated = Deployments.rotate_lagging()
      # D-216, #2129: and the requests about parked messages the cluster did not take.
      _requested = Deployments.write_parked_requests()
      # D-161: and the role bindings a deployment could not give its environment.
      _bound =
        Deployments.give_missed_role_bindings(pending_after: Keyword.fetch!(opts, :pending_after))

      {:ok, moved}
    end
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(@defaults, opts)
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
end

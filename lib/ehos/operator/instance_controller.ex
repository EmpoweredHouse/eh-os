defmodule Ehos.Operator.InstanceController do
  @moduledoc """
  Watches the data instances, CloudNativePG's `Cluster`s in `ehos-data`, and on each, bound or not,
  disarms and drops the managing role `ehos_sessions` with `Ehos.Operator.SessionsRole`, and writes
  the keeper's role with `Ehos.Operator.KeeperRole` (D-171).

  No deployment's pass covers an instance with no deployment, so this watch does: an instance is
  seen when it is added, and again at the periodic list, every 30 seconds, on the replica that
  holds the lease, which is how a step that waits is taken again. A change to a `Cluster` is not
  a step: CloudNativePG writes its status many times a minute, and each pass costs three reads
  of the API once the role is dropped.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, KeeperRole, SessionsRole, Settings}

  step(:handle_event)

  @doc "The watch this controller is given: every `Cluster` in `ehos-data`."
  @spec query() :: K8s.Operation.t()
  def query,
    do: K8s.Client.watch("postgresql.cnpg.io/v1", "Cluster", namespace: Binding.data_namespace())

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action, resource: cluster} = axn, _opts)
      when action in [:add, :reconcile] do
    _result = SessionsRole.disarm(axn.conn, cluster, Settings.current().environment())
    kept(cluster["metadata"]["name"], KeeperRole.keep(axn.conn, cluster))
    axn
  end

  def handle_event(axn, _opts), do: axn

  defp kept(instance, {:kept, lent}) when is_binary(lent),
    do: Logger.info("The keeper on #{instance} drops what #{lent} owns (D-171).")

  defp kept(instance, {:error, message}),
    do: Logger.warning("The keeper's role on #{instance}: #{message} (D-171).")

  defp kept(_instance, _result), do: :ok
end

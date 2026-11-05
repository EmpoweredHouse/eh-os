defmodule Ehos.Operator.OwnedController do
  @moduledoc """
  Watches what the operator made for deployments, the `Deployment`, the `Service`s, the
  `Ingress`es, the network rule and the Jobs in each environment's namespace, and reconciles their
  owner on any change (D-55): a `kubectl` edit is undone, a `Deployment` whose rollout moves is
  reported, and an owner being removed takes its next step once its Deployment or a Job has moved
  (#652), each within one pass rather than at the owner's next periodic one. Pods and what
  CloudNativePG drops in the data's namespace are not watched: a removal waiting on them still
  takes its next step at the periodic pass.

  The objects carry no owner reference, which cannot cross namespaces, so the owner is found by
  their labels: the `EhosDeployment` `<application>-<environment>` in EHOS's namespace, for an
  object in that environment's namespace or, an address, in `ehos-addresses` (D-117, #828).
  Anything else, an object without both labels or in another namespace, is left alone.

  The periodic list of these objects is not acted on: each owner's own periodic pass covers it.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, Environment, Kube, Workload}

  step(:handle_event)

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action, resource: object} = axn, _opts)
      when action in [:add, :modify, :delete] do
    with {:ok, name} <- owner(object),
         {:ok, owner} <- fetched(axn.conn, name) do
      Bonny.Operator.run(
        {:reconcile, owner},
        {Ehos.Operator.DeploymentController, []},
        axn.operator,
        axn.conn
      )
    end

    axn
  end

  def handle_event(axn, _opts), do: axn

  @doc """
  The name of the `EhosDeployment` that `object`, something the operator made in an environment's
  namespace or an address in `ehos-addresses`, belongs to: `{:ok, name}`, or `:none` when its
  labels or its namespace name none.
  """
  @spec owner(map()) :: {:ok, String.t()} | :none
  def owner(%{"metadata" => metadata}) do
    labels = metadata["labels"] || %{}
    {managed_by, operator} = Environment.managed_by()

    with ^operator <- labels[managed_by],
         application when is_binary(application) <- labels[Binding.application_label()],
         environment when is_binary(environment) <- labels[Environment.environment_label()],
         true <-
           metadata["namespace"] in [
             Environment.namespace_name(environment),
             Workload.addresses_namespace()
           ] do
      {:ok, application <> "-" <> environment}
    else
      _other -> :none
    end
  end

  def owner(_object), do: :none

  # Gone already, the owner has nothing left to reconcile: its finalizer removed what it made.
  defp fetched(conn, name) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           name
         ) do
      # Being deleted, it is reconciled too, which goes on with its removal: the Deployment scaled
      # to none, or a Job done, lets it take the next step now rather than at its periodic pass.
      {:ok, owner} ->
        {:ok, owner}

      {:error, :not_found} ->
        :none

      {:error, reason} ->
        Logger.warning("Reading #{name}, to reconcile it: #{Ehos.Cluster.describe(reason)}")
        :none
    end
  end
end

defmodule Ehos.Operator.NamespaceController do
  @moduledoc """
  Watches the namespaces the operator made for environments, and deletes each one whose
  `EhosEnvironment` is gone (D-170), with `Ehos.Operator.EnvironmentTeardown.left_behind/2`.

  An owner reference cannot point from a namespace to a namespaced object, so nothing in the
  cluster deletes a namespace whose object went without the operator's finalizer: a removal while
  the first pass was still making it, a deletion event missed, a crash in the middle of a pass. A
  namespace made after its object was deleted is seen when it is added; any other at the periodic
  list of these namespaces, every 30 seconds, on the replica that holds the lease.
  """

  use Bonny.ControllerV2

  alias Bonny.Axn
  alias Ehos.Operator.{Environment, EnvironmentTeardown}

  step(:handle_event)

  @doc "The watch this controller is given: the namespaces with the operator's environment labels."
  @spec query() :: K8s.Operation.t()
  def query do
    {managed_by, operator} = Environment.managed_by()

    K8s.Client.watch("v1", "Namespace")
    |> K8s.Selector.label(%{managed_by => operator})
    |> K8s.Selector.label_exists(Environment.environment_label())
  end

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action, resource: namespace} = axn, _opts)
      when action in [:add, :reconcile] do
    :ok = EnvironmentTeardown.left_behind(axn.conn, namespace)
    axn
  end

  def handle_event(axn, _opts), do: axn
end

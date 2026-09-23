defmodule Ehos.Operator.Manager do
  @moduledoc """
  Watches EHOS's cluster objects and hands each change to its controller (bonny's operator).

  Every change goes through the same pipeline: the controller decides, then the status it set is
  applied to the object and the events it recorded are published. Only one replica acts at a time,
  through a leader-election lease in the operator's namespace.
  """

  use Bonny.Operator, default_watch_namespace: "ehos-system"

  step(Bonny.Pluggable.Logger, level: :info)
  step(:delegate_to_controller)
  step(Bonny.Pluggable.ApplyStatus)
  step(Bonny.Pluggable.ApplyDescendants)

  @impl Bonny.Operator
  def controllers(watch_namespace, _opts) do
    [
      %{
        query:
          K8s.Client.watch(
            "#{Ehos.Cluster.group()}/v1alpha1",
            "EhosEnvironment",
            namespace: watch_namespace
          ),
        controller: Ehos.Operator.EnvironmentController
      }
    ]
  end

  @impl Bonny.Operator
  def crds, do: Ehos.Cluster.crds()
end

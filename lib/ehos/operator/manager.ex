defmodule Ehos.Operator.Manager do
  @moduledoc """
  Watches EHOS's cluster objects and hands each change to its controller (bonny's operator), and
  what it made for deployments, whose changes reconcile their owner (`Ehos.Operator.OwnedController`).

  Every change goes through the same pipeline: the controller decides, then the status it set is
  applied to the object and the events it recorded are published. Only one replica acts at a time,
  through a leader-election lease in the operator's namespace.
  """

  use Bonny.Operator, default_watch_namespace: Ehos.Cluster.namespace()

  alias Ehos.Operator.{
    Binding,
    Environment,
    InstanceController,
    NamespaceController,
    ResourceController,
    SessionController,
    SessionRoleController
  }

  # D-173: a periodic pass in a task of its own, which bonny's 5-second bound never cuts short.
  step(Ehos.Operator.Detached)
  step(Bonny.Pluggable.Logger, level: :info)
  # D-65: one pass at a time for each object, from the object as it is now, until its status is
  # written below.
  step(Ehos.Operator.OneAtATime)
  step(:delegate_to_controller)
  # An object deleted while it is being reconciled has no status left to write: safe mode logs the
  # NotFound and carries on, where the default would crash the pipeline.
  step(Bonny.Pluggable.ApplyStatus, safe_mode: true)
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
      },
      %{
        query:
          K8s.Client.watch(
            "#{Ehos.Cluster.group()}/v1alpha1",
            "EhosDeployment",
            namespace: watch_namespace
          ),
        controller: Ehos.Operator.DeploymentController
      },
      # D-172: a namespace whose environment is gone.
      %{
        query: NamespaceController.query(),
        controller: NamespaceController
      },
      # D-171: every data instance, bound or not, for its managing role.
      %{
        query: InstanceController.query(),
        controller: InstanceController
      },
      # D-171: a person's database session, and its role's object in ehos-data, whose changes
      # reconcile the session.
      %{
        query: SessionController.query(),
        controller: SessionController
      },
      %{
        query: SessionRoleController.query(),
        controller: SessionRoleController
      },
      # D-170: a database outside the installation, which the chart lists and the operator checks.
      %{
        query: ResourceController.query(),
        controller: ResourceController
      }
      | owned()
    ]
  end

  # D-55: what the operator made for deployments, in every namespace, by its labels.
  @owned [
    {"apps/v1", "Deployment"},
    {"v1", "Service"},
    {"networking.k8s.io/v1", "Ingress"},
    {"networking.k8s.io/v1", "NetworkPolicy"},
    {"batch/v1", "Job"}
  ]

  @doc false
  @spec owned() :: [map()]
  def owned do
    {managed_by, operator} = Environment.managed_by()

    for {api_version, kind} <- @owned do
      %{
        query:
          K8s.Client.watch(api_version, kind, namespace: :all)
          |> K8s.Selector.label(%{managed_by => operator})
          |> K8s.Selector.label_exists(Binding.application_label()),
        controller: Ehos.Operator.OwnedController
      }
    end
  end

  @impl Bonny.Operator
  def crds, do: Ehos.Cluster.crds()
end

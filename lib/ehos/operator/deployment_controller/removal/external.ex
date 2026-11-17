defmodule Ehos.Operator.DeploymentController.Removal.External do
  @moduledoc """
  Drops a binding's schema, roles, groups and passwords on a PostgreSQL database outside the
  installation, for `Ehos.Operator.DeploymentController.Removal` (D-100, D-170):

    1. the provisioning Job, asked to remove (`Ehos.Operator.ProvisionJob.removal_job/5`), checks
       that each of the binding's roles there is one it marked to drop, and drops them when the
       binding has no schema there: a binding whose roles were never made, or whose schema never
       was, is then done, and no Job tries to sign in as a role that is not there;
    2. otherwise the reclaim Job drops the schema as its owner role;
    3. a second removal Job drops the two roles and the two groups;
    4. the roles' password Secrets in `ehos-data` go.

  The operator connects to no database here, and reads no Secret in `ehos-data`.

  A Secret is deleted only once the Job dropped the roles, or found none of the binding's: a role
  of the same name that is another binding's, which its comment says, keeps the Job from dropping
  anything, and so keeps its password.
  """

  import Ehos.Operator.DeploymentController.Objects, only: [deleted: 6, each: 2]

  alias Ehos.Operator.{Binding, Kube, ProvisionJob}
  alias Ehos.Operator.DeploymentController.Data.External
  alias Ehos.Operator.DeploymentController.Objects

  @data Binding.data_namespace()

  @removal %{
    waiting: "Reclaiming",
    not_started: "NotReclaimed",
    unschedulable: "ReclaimUnschedulable",
    kind: "removal"
  }

  @doc """
  Drops `binding`'s schema, roles and groups, and then their passwords in `ehos-data`, for the
  deleted deployment whose uid is `deployment`: `:ok` once all are gone, or why the removal waits.
  `reclaimed` runs the reclaim Job, and answers `:ok` once it succeeded. Each step is safe to run
  again, so a pass that stopped is finished by the next.
  """
  @spec dropped(
          K8s.Conn.t(),
          Binding.t(),
          Ehos.Operator.Environment.t(),
          String.t(),
          (-> Objects.result())
        ) :: Objects.result()
  def dropped(conn, binding, settings, deployment, reclaimed) do
    entry = Map.fetch!(settings.external_resources, binding.resource)
    first = ProvisionJob.removal_job(binding, entry, settings, :before_reclaim, deployment)

    with {:finished, result} <- External.ran(conn, first, @removal),
         :ok <-
           schema_first(result, first, fn ->
             after_reclaim(
               conn,
               ProvisionJob.removal_job(binding, entry, settings, :after_reclaim, deployment),
               reclaimed
             )
           end) do
      each([:owner, :app], fn role ->
        deleted(conn, "v1", "Secret", @data, Binding.secret_name(binding, role), "NotReclaimed")
      end)
    end
  end

  # The binding's owner role owns its schema there: the reclaim Job drops it, then the roles go.
  defp schema_first({:ok, %{"reason" => "SchemaNotDropped"}}, _job, then), do: then.()
  defp schema_first(result, job, _then), do: removed(result, job["metadata"]["name"])

  defp after_reclaim(conn, job, reclaimed) do
    with :ok <- reclaimed.(),
         {:finished, result} <- External.ran(conn, job, @removal),
         do: removed(result, job["metadata"]["name"])
  end

  defp removed({:ok, %{"removed" => true}}, _name), do: :ok

  defp removed({:ok, %{"reason" => reason, "message" => message}}, _name),
    do: {:error, reason, message <> " EHOS tries again within 5 minutes."}

  defp removed(:error, name),
    do:
      {:error, "RemovalFailed",
       "The removal Job #{name} ended without a result; its pod's log says why. EHOS tries " <>
         "again within 5 minutes."}

  defp removed({:unread, why}, name),
    do: {:error, "Reclaiming", "The removal Job #{name}'s result cannot be read now: #{why}"}

  @doc """
  Why the reclaim Job of a binding on `resource` failed, as its check last found it: the database
  does not answer, or its certificate does not verify (`DatabaseUnreachable`), with the check's
  message; `nil` when the check found neither, or cannot be read.
  """
  @spec unanswered(K8s.Conn.t(), String.t()) :: Objects.error() | nil
  def unanswered(conn, resource) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosResource",
           Ehos.Cluster.namespace(),
           resource
         ) do
      {:ok, object} -> object |> get_in(["status", "checks"]) |> List.wrap() |> unanswered_line()
      {:error, _reason} -> nil
    end
  end

  defp unanswered_line(lines) do
    case Enum.find(lines, &(&1["name"] in ["reachable", "certificate"] and &1["passed"] == false)) do
      %{"message" => message} ->
        {:error, "DatabaseUnreachable",
         "The reclaim Job cannot reach the database outside the installation: #{message} The " <>
           "teardown waits, and the reclaim Job runs again."}

      _passed ->
        nil
    end
  end
end

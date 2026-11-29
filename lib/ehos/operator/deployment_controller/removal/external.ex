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

  On a database the chart marks gone for good (D-192), `left/3` drops nothing there and deletes
  only the passwords that the binding's confirmed copies say it wrote: there is no Job to tell its
  roles from another's.
  """

  require Logger

  import Ehos.Operator.DeploymentController.Objects, only: [deleted: 6, each: 2]

  alias Ehos.Operator.{Binding, Kube, ProvisionJob}
  alias Ehos.Operator.DeploymentController.Data.{External, Passwords}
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
        deleted(
          conn,
          "v1",
          "Secret",
          @data,
          Binding.data_secret_name(binding, role, settings),
          "NotReclaimed"
        )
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
  Lets `binding`'s data go on a database the chart marks gone for good (D-192): nothing is dropped
  there, the password Secrets in `ehos-data` that its confirmed copies say it wrote go, and the
  answer, `{:left, message}`, says what was left, which the caller says in a warning of its log
  and an event. It waits until the resource's `EhosResource` also reports `Gone`, so the governance plane,
  which reads that status and not the operator's settings, records what was left when it deletes
  the binding.
  """
  @spec left(K8s.Conn.t(), Binding.t(), Ehos.Operator.Environment.t()) ::
          {:left, String.t()} | Objects.error()
  def left(conn, binding, %{external_resources: external} = settings) do
    %{gone: true} = Map.fetch!(external, binding.resource)

    with :ok <- reported_gone(conn, binding.resource),
         {:ok, written} <- confirmed_copies(conn, binding),
         :ok <-
           each(written, fn role ->
             deleted(
               conn,
               "v1",
               "Secret",
               @data,
               Binding.data_secret_name(binding, role, settings),
               "NotReclaimed"
             )
           end) do
      message =
        "The installation's values mark #{binding.resource} gone for good: the schema " <>
          "#{binding.schema} and its roles there are left as they are. Each password in " <>
          "ehos-data that a confirmed copy shows the deployment wrote is deleted, and any other " <>
          "stays, as does one under an earlier name, if there is one."

      Logger.warning(
        "Deployment #{binding.application}-#{binding.environment}: #{message} The audit " <>
          "record names them."
      )

      {:left, message}
    end
  end

  # #1814: `Data.Passwords` confirms a copy in the environment only once ehos-data holds its
  # password, and the copies go only after this. For a role without a confirmed copy, the binding
  # may never have written the Secret of its name, which the operator may not read, and it stays.
  # Since D-202 only a binding of the same names on the same resource has it, such as an
  # environment made again there whose claim the provisioning Job then refused (DataKept,
  # RoleTaken), and whose kept Secret could be there under it.
  defp confirmed_copies(conn, binding) do
    namespace = Binding.namespace(binding)

    Enum.reduce_while([:owner, :app], {:ok, []}, fn role, {:ok, written} ->
      name = Binding.secret_name(binding, role)

      case Kube.current().get(conn, "v1", "Secret", namespace, name) do
        {:ok, copy} ->
          {:cont, {:ok, if(Passwords.pending?(copy), do: written, else: written ++ [role])}}

        {:error, :not_found} ->
          {:cont, {:ok, written}}

        {:error, reason} ->
          {:halt, {:error, "NotReclaimed", "Secret #{name}: #{Ehos.Cluster.describe(reason)}"}}
      end
    end)
  end

  defp reported_gone(conn, resource) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosResource",
           Ehos.Cluster.namespace(),
           resource
         ) do
      {:ok, object} ->
        if gone_reported?(object), do: :ok, else: not_reported_gone(resource)

      {:error, reason} ->
        {:error, "NotReclaimed", "EhosResource #{resource}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp gone_reported?(object) do
    generation = get_in(object, ["metadata", "generation"])

    object
    |> get_in(["status", "conditions"])
    |> List.wrap()
    |> Enum.any?(
      &match?(
        %{
          "type" => "Fit",
          "status" => "False",
          "reason" => "Gone",
          "observedGeneration" => ^generation
        },
        &1
      )
    )
  end

  defp not_reported_gone(resource),
    do:
      {:error, "WaitingForGone",
       "The installation's values mark #{resource} gone for good, and its EhosResource does not " <>
         "say so yet. The teardown waits for the operator's next check of it, and then drops " <>
         "nothing there."}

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

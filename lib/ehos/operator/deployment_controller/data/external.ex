defmodule Ehos.Operator.DeploymentController.Data.External do
  @moduledoc """
  Provides a deployment's data on a PostgreSQL database outside the installation the chart lists
  (D-170), in this order:

    1. the resource's check passed: its `EhosResource` is `Fit` for its current generation, so no
       Job runs as a managing role the check found unfit;
    2. each role's password and its copy, as on an instance (`Data.Passwords`);
    3. the rule that lets the application's pods reach the database's address ranges on its port;
    4. the provisioning Job in `ehos-data` (`Ehos.Operator.ProvisionJob`), which makes the roles,
       the groups and the schema as the managing role, and whose result it reads from the Job's
       pod's log; a refusal is the reason the deployment waits for, until the Job goes with its
       TTL and the next pass runs it again;
    5. the grants Job, as on an instance, named after the provisioning Job.

  The operator connects to no database here, and reads no Secret in `ehos-data`.
  """

  @behaviour Ehos.Operator.DeploymentController.Data

  import Ehos.Operator.DeploymentController.Objects, only: [applied: 3, each: 2, describe: 1]

  alias Ehos.Operator.DeploymentController.Objects

  alias Ehos.Operator.{Binding, Environment, Kube, Provision, ProvisionJob, ResourceController}
  alias Ehos.Operator.DeploymentController.Data.{GrantsRun, Passwords}
  alias Ehos.Operator.DeploymentController.Jobs

  @data Binding.data_namespace()
  @log_bytes 65_536

  @impl true
  def provision(conn, binding, settings, granted) do
    entry = Map.fetch!(settings.external_resources, binding.resource)

    with {:ok, checked} <- fit(conn, binding.resource, entry),
         :ok <- not_another_bindings(conn, binding),
         {:ok, copies} <- Passwords.written(conn, binding, settings),
         :ok <-
           applied(conn, Binding.network_policy(binding, settings), "NetworkPolicyNotApplied") do
      provisioning = ProvisionJob.job(binding, entry, settings, copies, checked)
      name = provisioning["metadata"]["name"]
      grants = Binding.job_name(binding, settings, name)

      if granted == grants,
        do: {:ok, grants},
        else: granted_after(conn, binding, settings, provisioning, granted)
    end
  end

  # A grants Job already there follows a provisioning that succeeded: it is waited for, even once
  # the provisioning Job has gone with its TTL, which would otherwise run again.
  defp granted_after(conn, binding, settings, %{"metadata" => %{"name" => name}} = job, granted) do
    grants = Binding.grants_job(binding, settings, name)

    conn
    |> Kube.current().get(
      "batch/v1",
      "Job",
      Binding.namespace(binding),
      grants["metadata"]["name"]
    )
    |> granted_after(conn, binding, job, grants, granted)
  end

  defp granted_after({:ok, _there}, conn, binding, _job, grants, granted),
    do: GrantsRun.run(conn, binding, grants, granted)

  defp granted_after({:error, :not_found}, conn, binding, job, grants, granted) do
    with :ok <- provisioned(conn, job), do: GrantsRun.run(conn, binding, grants, granted)
  end

  defp granted_after({:error, reason}, _conn, _binding, _job, _grants, _granted),
    do: {:error, "GrantsNotStarted", describe(reason)}

  # D-55: `a` in `b-c` and `a-b` in `c` name one schema, and so, on an instance, one password's
  # Secret in ehos-data. Their deployments share a name, so the two never run at once; but a
  # removal keeps the roles of a binding on an instance, with their DatabaseRoles and that Secret,
  # which CloudNativePG reloads. A binding here whose roles' objects say another's is refused
  # before its password replaces theirs. An operator that may not look there, under a chart from
  # before #1820 that listed no instance, finds no such object. A binding kept here has Secrets of
  # its own names
  # (D-198, D-202), and its claim refuses the other in the provisioning Job.
  defp not_another_bindings(conn, binding) do
    each([:owner, :app], &role_object_ours(conn, binding, &1))
  end

  defp role_object_ours(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, %{"metadata" => metadata}} -> ours(metadata["labels"] || %{}, binding)
      {:error, :not_found} -> :ok
      {:error, {:forbidden, _message}} -> :ok
      {:error, reason} -> {:error, "RoleNotApplied", describe(reason)}
    end
  end

  defp ours(labels, binding) do
    if labels[Binding.application_label()] == binding.application and
         labels[Environment.environment_label()] == binding.environment,
       do: :ok,
       else:
         {:error, "RoleTaken",
          "The roles of #{binding.schema} are another binding's, kept on an instance."}
  end

  # D-170: the check's word, which the operator wrote: a managing role it found unfit runs nothing.
  # #1720: and what the pass signed in with, which the provisioning Job holds itself to.
  defp fit(conn, resource, entry) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosResource",
           Ehos.Cluster.namespace(),
           resource
         ) do
      {:ok, object} ->
        if ResourceController.agrees?(entry, object["spec"] || %{}),
          do: fitness(object, resource),
          else:
            {:error, "ResourceNotChecked",
             "The database #{resource}'s entry changed, and its check has not run since. The " <>
               "deployment waits for the check of the entry as it is now."}

      {:error, :not_found} ->
        {:error, "ResourceNotChecked",
         "The database #{resource} has no EhosResource yet, so it is not checked."}

      {:error, reason} ->
        {:error, "ResourceNotChecked", "The database #{resource}'s check: #{describe(reason)}"}
    end
  end

  # The condition's generation is the object's when the result was written; the status's is the
  # one the Job checked. Both must be the object's now, or the result is of the entry before.
  defp fitness(object, resource) do
    generation = get_in(object, ["metadata", "generation"])

    condition =
      Enum.find(get_in(object, ["status", "conditions"]) || [], &(&1["type"] == "Fit")) || %{}

    condition =
      if get_in(object, ["status", "observedGeneration"]) == generation, do: condition, else: %{}

    case {condition, get_in(object, ["status", "checkedWith"])} do
      {%{"status" => "True", "observedGeneration" => ^generation},
       %{"caDigest" => ca_digest, "role" => role}} ->
        {:ok, %{ca_digest: ca_digest, role: role}}

      # A failed check of the entry as it is now; one of the entry before waits for the next.
      {%{"status" => "False", "observedGeneration" => ^generation, "message" => message}, _with} ->
        {:error, "ResourceNotFit",
         "The check of the database #{resource} does not pass: #{message} The administrator " <>
           "of the installation fixes what the check says."}

      # #1720: a pass an operator before it wrote, which does not say what it signed in with.
      {%{"status" => "True", "observedGeneration" => ^generation}, _unrecorded} ->
        {:error, "ResourceNotChecked",
         "The check of the database #{resource} does not say what it signed in with. The " <>
           "deployment waits for the next check, within 5 minutes."}

      _unknown ->
        {:error, "ResourceNotChecked",
         "EHOS has not checked the database #{resource} yet. The deployment waits for the " <>
           "check, which runs when its entry changes."}
    end
  end

  @provisioning %{
    waiting: "Provisioning",
    not_started: "ProvisioningNotStarted",
    unschedulable: "ProvisioningUnschedulable",
    kind: "provisioning"
  }

  defp provisioned(conn, %{"metadata" => %{"name" => name}} = job) do
    case ran(conn, job, @provisioning) do
      {:finished, result} -> reported(result, name)
      waiting -> waiting
    end
  end

  @typedoc """
  The words a Job's state is said in: the reason while it waits or runs, when it cannot be
  started, and when it cannot be placed, and what the Job is called.
  """
  @type words :: %{
          waiting: String.t(),
          not_started: String.t(),
          unschedulable: String.t(),
          kind: String.t()
        }

  @typedoc """
  What a provisioning Job's pod said, once it finished: its result, `:error` when it printed none,
  or `{:unread, why}` when its log cannot be read now.
  """
  @type finished :: {:ok, Provision.result()} | :error | {:unread, String.t()}

  @doc """
  Runs `job`, a provisioning Job or one asked to remove (`Ehos.Operator.ProvisionJob`), in
  `ehos-data`: starts it once no other Job of its application is running there, and answers what
  its pod said once it finished, or why it waits, in `words`.
  """
  @spec ran(K8s.Conn.t(), map(), words()) :: {:finished, finished()} | Objects.error()
  def ran(conn, %{"metadata" => %{"name" => name}} = job, words) do
    case Kube.current().get(conn, "batch/v1", "Job", @data, name) do
      {:error, :not_found} -> after_earlier(conn, job, words)
      {:ok, found} -> state(conn, found, words)
      {:error, reason} -> {:error, words.not_started, describe(reason)}
    end
  end

  # One Job at a time for an application: an earlier provisioning, made with a password the copies
  # no longer hold, would set it after this one set the new one, if it ran last; and a removal
  # drops what a provisioning still running would make.
  defp after_earlier(conn, %{"metadata" => %{"name" => name, "labels" => labels}} = job, words) do
    prefix = String.replace(name, ~r/[0-9a-f]{10}\z/, "")

    case Kube.current().list(conn, "batch/v1", "Job", @data, labels) do
      {:ok, jobs} ->
        jobs
        |> Enum.map(&get_in(&1, ["metadata", "name"]))
        |> Enum.zip(jobs)
        |> Enum.find(fn {other, found} ->
          other != name and String.starts_with?(other, prefix) and not finished?(found)
        end)
        |> started_after(conn, job, words)

      {:error, reason} ->
        {:error, words.not_started, describe(reason)}
    end
  end

  defp started_after(nil, conn, %{"metadata" => %{"name" => name}} = job, words),
    do: started(Kube.current().create(conn, job), name, words)

  defp started_after({earlier, _job}, _conn, _job_now, words),
    do:
      {:error, words.waiting,
       "The Job #{earlier}, which provisions or removes the same application's data, is " <>
         "still running; the #{words.kind} Job waits for it."}

  defp started(result, name, words) when result in [:ok, {:error, :already_exists}],
    do: {:error, words.waiting, "The #{words.kind} Job #{name} is starting."}

  defp started({:error, reason}, _name, words), do: {:error, words.not_started, describe(reason)}

  defp state(conn, job, words) do
    if finished?(job),
      do: {:finished, result(conn, job)},
      else: Jobs.running(conn, job, {words.waiting, words.unschedulable, words.kind})
  end

  defp finished?(job) do
    Enum.any?(
      get_in(job, ["status", "conditions"]) || [],
      &(&1["type"] in ["Complete", "Failed"] and &1["status"] == "True")
    )
  end

  # The Job's own pods, by its selector, which names its uid: not a pod of an earlier Job of the
  # same name, whose result may be another.
  defp result(conn, job) do
    selector =
      get_in(job, ["spec", "selector", "matchLabels"]) ||
        %{"batch.kubernetes.io/job-name" => job["metadata"]["name"]}

    with {:ok, [pod | _rest]} <- Kube.current().list(conn, "v1", "Pod", @data, selector),
         {:ok, log} <- Kube.current().log(conn, @data, pod["metadata"]["name"], @log_bytes) do
      ProvisionJob.result(log)
    else
      {:ok, []} -> :error
      {:error, reason} -> {:unread, describe(reason)}
    end
  end

  defp reported({:ok, %{"provisioned" => true}}, _name), do: :ok

  defp reported({:ok, %{"reason" => reason, "message" => message}}, _name),
    do: {:error, reason, message <> " EHOS tries again within 5 minutes."}

  defp reported(:error, name),
    do:
      {:error, "ProvisioningFailed",
       "The provisioning Job #{name} ended without a result; its pod's log says why. EHOS " <>
         "tries again within 5 minutes."}

  defp reported({:unread, why}, name),
    do:
      {:error, "Provisioning", "The provisioning Job #{name}'s result cannot be read now: #{why}"}
end

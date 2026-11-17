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

  import Ehos.Operator.DeploymentController.Objects, only: [applied: 3, describe: 1]

  alias Ehos.Operator.{Binding, Kube, ProvisionJob}
  alias Ehos.Operator.DeploymentController.Data.{GrantsRun, Passwords}
  alias Ehos.Operator.DeploymentController.Jobs

  @data Binding.data_namespace()
  @log_bytes 65_536

  @impl true
  def provision(conn, binding, settings, granted) do
    entry = Map.fetch!(settings.external_resources, binding.resource)

    with :ok <- fit(conn, binding.resource),
         {:ok, copies} <- Passwords.written(conn, binding, settings),
         :ok <-
           applied(conn, Binding.network_policy(binding, settings), "NetworkPolicyNotApplied") do
      provisioning = ProvisionJob.job(binding, entry, settings, copies)
      name = provisioning["metadata"]["name"]
      grants = Binding.job_name(binding, settings, name)

      if granted == grants,
        do: {:ok, grants},
        else: granted_after(conn, binding, settings, provisioning, granted)
    end
  end

  defp granted_after(conn, binding, settings, %{"metadata" => %{"name" => name}} = job, granted) do
    with :ok <- provisioned(conn, job),
         do: GrantsRun.run(conn, binding, Binding.grants_job(binding, settings, name), granted)
  end

  # D-170: the check's word, which the operator wrote: a managing role it found unfit runs nothing.
  defp fit(conn, resource) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosResource",
           Ehos.Cluster.namespace(),
           resource
         ) do
      {:ok, object} ->
        fitness(object, resource)

      {:error, :not_found} ->
        {:error, "ResourceNotChecked",
         "The database #{resource} has no EhosResource yet, so it is not checked."}

      {:error, reason} ->
        {:error, "ResourceNotChecked", "The database #{resource}'s check: #{describe(reason)}"}
    end
  end

  defp fitness(object, resource) do
    generation = get_in(object, ["metadata", "generation"])

    condition =
      Enum.find(get_in(object, ["status", "conditions"]) || [], &(&1["type"] == "Fit")) || %{}

    case condition do
      %{"status" => "True", "observedGeneration" => ^generation} ->
        :ok

      %{"status" => "False", "message" => message} ->
        {:error, "ResourceNotFit",
         "The check of the database #{resource} does not pass: #{message} The administrator " <>
           "of the installation fixes what the check says."}

      _unknown ->
        {:error, "ResourceNotChecked",
         "EHOS has not checked the database #{resource} yet. The deployment waits for the " <>
           "check, which runs when its entry changes."}
    end
  end

  defp provisioned(conn, %{"metadata" => %{"name" => name}} = job) do
    case Kube.current().get(conn, "batch/v1", "Job", @data, name) do
      {:error, :not_found} -> started(Kube.current().create(conn, job), name)
      {:ok, found} -> state(conn, found, name)
      {:error, reason} -> {:error, "ProvisioningNotStarted", describe(reason)}
    end
  end

  defp started(result, name) when result in [:ok, {:error, :already_exists}],
    do: {:error, "Provisioning", "The provisioning Job #{name} is starting."}

  defp started({:error, reason}, _name), do: {:error, "ProvisioningNotStarted", describe(reason)}

  defp state(conn, job, name) do
    if finished?(job),
      do: conn |> result(name) |> reported(name),
      else: Jobs.running(conn, job, {"Provisioning", "ProvisioningUnschedulable", "provisioning"})
  end

  defp finished?(job) do
    Enum.any?(
      get_in(job, ["status", "conditions"]) || [],
      &(&1["type"] in ["Complete", "Failed"] and &1["status"] == "True")
    )
  end

  defp result(conn, job) do
    with {:ok, [pod | _rest]} <-
           Kube.current().list(conn, "v1", "Pod", @data, %{"batch.kubernetes.io/job-name" => job}),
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

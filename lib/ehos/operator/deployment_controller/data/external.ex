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
  @environment_pattern ~r/\A[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?\z/

  @impl true
  def provision(conn, binding, settings, granted) do
    entry = Map.fetch!(settings.external_resources, binding.resource)

    with :ok <- fit(conn, binding.resource),
         :ok <- not_another_bindings(conn, binding),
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

  # A grants Job already there follows a provisioning that succeeded: it is waited for, even once
  # the provisioning Job has gone with its TTL, which would otherwise run again.
  defp granted_after(conn, binding, settings, %{"metadata" => %{"name" => name}} = job, granted) do
    grants = Binding.grants_job(binding, settings, name)

    case Kube.current().get(
           conn,
           "batch/v1",
           "Job",
           Binding.namespace(binding),
           grants["metadata"]["name"]
         ) do
      {:ok, _there} ->
        GrantsRun.run(conn, binding, grants, granted)

      _not_there ->
        with :ok <- provisioned(conn, job), do: GrantsRun.run(conn, binding, grants, granted)
    end
  end

  # D-55: `a` in `b-c` and `a-b` in `c` name one schema, and so one password's Secret in ehos-data.
  # On an instance the roles' objects say whose it is; here the operator writes the Secret before
  # the Job reads PostgreSQL, so another binding of the same schema whose password's copy is there
  # refuses this one before its password replaces that binding's.
  defp not_another_bindings(conn, binding) do
    binding
    |> same_schema()
    |> Enum.find_value(:ok, &copy_of(conn, &1))
  end

  defp same_schema(%Binding{application: application, environment: environment} = binding) do
    words = String.split("#{application}-#{environment}", "-")

    for at <- 1..(length(words) - 1)//1,
        {first, rest} <- [Enum.split(words, at)],
        other = %{binding | application: Enum.join(first, "-"), environment: Enum.join(rest, "-")},
        other.application != application,
        Ehos.Cluster.application_name?(other.application),
        other.environment =~ @environment_pattern,
        do: other
  end

  defp copy_of(conn, other) do
    case Kube.current().get(
           conn,
           "v1",
           "Secret",
           Binding.namespace(other),
           Binding.secret_name(other, :owner)
         ) do
      {:ok, copy} -> taken(copy, other)
      {:error, :not_found} -> nil
      {:error, reason} -> {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  defp taken(copy, other) do
    labels = get_in(copy, ["metadata", "labels"]) || %{}

    if labels == Map.take(Binding.labels(other), Map.keys(labels)) and labels != %{},
      do:
        {:error, "RoleTaken",
         "The roles of #{other.schema} are #{other.application} in #{other.environment}'s."},
      else: nil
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
      do: conn |> result(job) |> reported(name),
      else: Jobs.running(conn, job, {"Provisioning", "ProvisioningUnschedulable", "provisioning"})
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

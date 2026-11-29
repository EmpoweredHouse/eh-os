defmodule Ehos.Operator.DeploymentController.Data.GrantsRun do
  @moduledoc """
  Runs a binding's grants Job in the environment's namespace (D-54), whoever provides its
  database, and answers its name once it has succeeded. A Job that failed before the binding was
  ever granted is removed with the passwords' copies, so the next pass writes new passwords.
  """

  import Ehos.Operator.DeploymentController.Objects, only: [deleted: 6, describe: 1]

  alias Ehos.Operator.{Binding, Kube}
  alias Ehos.Operator.DeploymentController.{Jobs, Objects}

  @doc """
  Runs `job` for `binding`, unless it has succeeded: `{:ok, name}` once it has, and the condition's
  reason and message while it starts, runs or after it failed. `granted` is the grants Job that
  last succeeded for the deployment, nil when none has.
  """
  @spec run(K8s.Conn.t(), Binding.t(), map(), String.t() | nil) ::
          {:ok, String.t()} | Objects.error()
  def run(conn, binding, job, granted) do
    namespace = Binding.namespace(binding)
    name = job["metadata"]["name"]

    case Kube.current().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> started(Kube.current().create(conn, job), name)
      {:ok, found} -> job_state(conn, binding, found, name, granted)
      {:error, reason} -> {:error, "GrantsNotStarted", describe(reason)}
    end
  end

  defp started(result, name) when result in [:ok, {:error, :already_exists}],
    do: {:error, "Granting", "The grants Job #{name} is starting."}

  defp started({:error, reason}, _name), do: {:error, "GrantsNotStarted", describe(reason)}

  defp job_state(conn, binding, job, name, granted) do
    status = job["status"] || %{}

    cond do
      (status["succeeded"] || 0) > 0 -> {:ok, name}
      Jobs.failed?(status) and is_nil(granted) -> retried(conn, binding, name)
      Jobs.failed?(status) -> kept(name, status)
      true -> Jobs.running(conn, job, {"Granting", "GrantsUnschedulable", "grants"})
    end
  end

  # A binding whose grants once succeeded logs in with its passwords: a Job that fails now, after
  # an upgrade of EHOS's image for instance, is kept with its logs, and the passwords with it. Its
  # TTL removes it in an hour, and the next pass runs it again.
  # One that ran out of its deadline may never have run (#892): its logs may be empty, and the
  # namespace's events say whether the scheduler placed its pod.
  defp kept(name, status) do
    why =
      if deadline_exceeded?(status),
        do:
          "did not finish within its deadline; its pod may never have been scheduled, as the " <>
            "namespace's events say",
        else: "failed; its logs say why"

    {:error, "GrantsFailed",
     "The grants Job #{name} #{why}. It runs again once its TTL removes it."}
  end

  defp deadline_exceeded?(status) do
    Enum.any?(
      status["conditions"] || [],
      &(&1["type"] == "Failed" and &1["status"] == "True" and &1["reason"] == "DeadlineExceeded")
    )
  end

  # A binding that never logged in: its Job ran out of its retries and its deadline, and a password
  # the operator cannot check is the one cause it can remove. The Job and the copies go, so the
  # next pass writes new passwords into both places and runs the Job again, at most once per Job's
  # life, ten minutes. Nothing uses these passwords yet.
  defp retried(conn, binding, name) do
    namespace = Binding.namespace(binding)

    with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "GrantsFailed"),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :owner),
             "GrantsFailed"
           ),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :app),
             "GrantsFailed"
           ) do
      {:error, "GrantsFailed",
       "The grants Job #{name} failed before this binding was ever granted. It runs again " <>
         "with new passwords."}
    end
  end
end

defmodule Ehos.Operator.DeploymentController.Jobs do
  @moduledoc """
  Reads the state of a Job the operator runs for a deployment, the grants Job or the reclaim Job:
  whether it failed, and why it is still running.
  """

  alias Ehos.Operator.DeploymentController.Objects
  alias Ehos.Operator.Kube

  @doc """
  The answer for a Job that has neither succeeded nor failed: `reason`, or `unschedulable` with
  the scheduler's reason when its pod cannot be placed (#892). `kind` names the Job in the message.

  A Job's pod the scheduler cannot place, on a node with no CPU to spare for instance, waits until
  the Job's deadline, so its status gives the scheduler's reason rather than "running". A pod that
  is ready, or a pod list that cannot be read, says nothing more.
  """
  @spec running(K8s.Conn.t(), map(), {String.t(), String.t(), String.t()}) :: Objects.error()
  def running(conn, job, {reason, unschedulable, kind}) do
    name = job["metadata"]["name"]

    case unscheduled(conn, job) do
      nil -> {:error, reason, "The #{kind} Job #{name} is running."}
      why -> {:error, unschedulable, "The #{kind} Job #{name} cannot be scheduled: #{why}"}
    end
  end

  # The Job's own pods, by its selector, which names its uid: not a pod of an earlier Job of the
  # same name still being deleted.
  defp unscheduled(conn, job) do
    selector = get_in(job, ["spec", "selector", "matchLabels"]) || %{}

    with true <- ((job["status"] || %{})["ready"] || 0) == 0,
         {:ok, pods} <-
           Kube.current().list(conn, "v1", "Pod", job["metadata"]["namespace"], selector) do
      pods
      |> Enum.reject(&get_in(&1, ["metadata", "deletionTimestamp"]))
      |> Enum.find_value(&unscheduled/1)
    else
      _ready_or_unread -> nil
    end
  end

  defp unscheduled(pod) do
    Enum.find_value(get_in(pod, ["status", "conditions"]) || [], fn
      %{"type" => "PodScheduled", "status" => "False", "reason" => "Unschedulable"} = condition ->
        condition["message"] || "no node has room for it."

      _condition ->
        nil
    end)
  end

  @doc "Whether the Job's status has the condition `Failed`."
  @spec failed?(map()) :: boolean()
  def failed?(status) do
    Enum.any?(status["conditions"] || [], &(&1["type"] == "Failed" and &1["status"] == "True"))
  end
end

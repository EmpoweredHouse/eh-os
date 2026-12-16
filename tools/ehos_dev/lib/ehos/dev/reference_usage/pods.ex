defmodule Ehos.Dev.ReferenceUsage.Pods do
  @moduledoc """
  Names the pods whose cgroups `Ehos.Dev.ReferenceUsage.Cgroup` reads, from
  `kubectl get pods --all-namespaces --output json`: each pod's namespace, its name, the workload it
  belongs to, when it was made, and when it became ready.

  A pod's workload outlives the pod: a Deployment's pods are named after a ReplicaSet that each
  rollout replaces, so the workload is the ReplicaSet's name without its last part. A
  StatefulSet's, a DaemonSet's, a Job's and a CloudNativePG `Cluster`'s pods take their owner's
  name; a pod without an owner keeps its own.
  """

  @typedoc "One pod, as `parse/1` reads it."
  @type pod :: %{
          namespace: String.t(),
          name: String.t(),
          workload: String.t(),
          created: DateTime.t() | nil,
          ready: DateTime.t() | nil
        }

  @doc """
  Lists every pod of the cluster `context` through `runner`, by UID. A `kubectl` still running
  after `timeout` milliseconds is killed.
  """
  @spec list(module(), String.t(), pos_integer()) ::
          {:ok, %{String.t() => pod()}} | {:error, String.t()}
  def list(runner, context, timeout) do
    args = ["--context", context, "get", "pods", "--all-namespaces", "--output", "json"]

    case runner.run_bounded("kubectl", args, timeout) do
      {output, 0} -> parse(output)
      {:error, :not_found} -> {:error, "`kubectl` is not installed"}
      {:error, :timeout} -> {:error, "listing the pods took more than #{timeout} ms"}
      {output, status} -> {:error, "listing the pods failed (#{status}):\n#{output}"}
    end
  end

  @doc """
  The pods in kubectl's JSON list, by UID. kubectl's warnings may come before the JSON, in the
  same output, so the list starts at its first line that opens an object.
  """
  @spec parse(String.t()) :: {:ok, %{String.t() => pod()}} | {:error, String.t()}
  def parse(output) do
    json =
      output
      |> String.split("\n")
      |> Enum.drop_while(&(not String.starts_with?(&1, "{")))
      |> Enum.join("\n")

    case Jason.decode(json) do
      {:ok, %{"items" => items}} when is_list(items) ->
        {:ok, Map.new(items, &pod/1)}

      _other ->
        {:error, "kubectl listed the pods in a form this does not read"}
    end
  end

  defp pod(%{"metadata" => metadata} = item) do
    {metadata["uid"],
     %{
       namespace: metadata["namespace"],
       name: metadata["name"],
       workload: workload(metadata),
       created: time(metadata["creationTimestamp"]),
       ready: ready(get_in(item, ["status", "conditions"]))
     }}
  end

  @doc """
  The workload a pod belongs to, from its metadata.

      iex> Ehos.Dev.ReferenceUsage.Pods.workload(%{"name" => "ehos-governance-7d9f-x2k4p",
      ...>   "ownerReferences" => [%{"kind" => "ReplicaSet", "name" => "ehos-governance-7d9f"}]})
      "ehos-governance"
      iex> Ehos.Dev.ReferenceUsage.Pods.workload(%{"name" => "shared-1",
      ...>   "ownerReferences" => [%{"kind" => "Cluster", "name" => "shared"}]})
      "shared"
      iex> Ehos.Dev.ReferenceUsage.Pods.workload(%{"name" => "kube-apiserver"})
      "kube-apiserver"
  """
  @spec workload(map()) :: String.t()
  def workload(%{"ownerReferences" => [%{"kind" => "ReplicaSet", "name" => owner} | _]}),
    do: owner |> String.split("-") |> Enum.drop(-1) |> Enum.join("-")

  def workload(%{"ownerReferences" => [%{"name" => owner} | _]}), do: owner
  def workload(%{"name" => name}), do: name

  defp ready(conditions) when is_list(conditions) do
    Enum.find_value(conditions, fn
      %{"type" => "Ready", "status" => "True", "lastTransitionTime" => at} -> time(at)
      _other -> nil
    end)
  end

  defp ready(_none), do: nil

  defp time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      _other -> nil
    end
  end

  defp time(_none), do: nil
end

defmodule Ehos.Environments.Cluster do
  @moduledoc """
  The governance plane's side of an environment in the cluster: it writes the `EhosEnvironment`
  object and reads back the status the operator wrote (D-28, D-55). It writes EHOS objects in
  `ehos-system` and nothing else, which is all its `Role` allows.

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Environments.ClusterMock`
  in tests). The implementation is `Ehos.Environments.Cluster.Kubernetes`, chosen with
  `config :ehos, :environments_cluster`. Every call answers within `timeout/0`: they are made
  while a person waits, inside a decision's transaction.
  """

  alias Ehos.Environments.Environment

  @typedoc "What the operator reported about an environment."
  @type status :: %{
          type: String.t() | nil,
          ready: boolean() | :unknown,
          reason: String.t() | nil,
          message: String.t() | nil,
          clamped: String.t() | nil,
          deleting: boolean()
        }

  @doc "Writes the environment's object, creating it or making it equal to `environment`."
  @callback apply_environment(Environment.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "Deletes the environment's object. One that is already gone is `:ok`."
  @callback delete_environment(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  The status of the environment's object, or `{:error, :not_found}` when there is no such object.
  An object being deleted still exists, with `deleting: true`.
  """
  @callback environment_status(name :: String.t()) ::
              {:ok, status()} | {:error, Ehos.Cluster.error()}

  @doc "The status of every environment's object, by name."
  @callback environment_statuses() ::
              {:ok, %{optional(String.t()) => status()}} | {:error, Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @doc "The implementation configured for this node."
  @spec impl() :: module()
  def impl,
    do: Application.get_env(:ehos, :environments_cluster, Ehos.Environments.Cluster.Kubernetes)

  @doc """
  The status an `EhosEnvironment` object carries, read from its `Ready` condition (D-28). No
  condition yet is `:unknown`. `clamped` is what the operator said it held to the installation's
  ceiling, from its `QuotaClamped` condition, or nil when it held nothing (D-143).
  """
  @spec status(map()) :: status()
  def status(object) do
    conditions = object |> get_in(["status", "conditions"]) |> List.wrap()
    ready = Enum.find(conditions, &(is_map(&1) and &1["type"] == "Ready"))
    clamped = Enum.find(conditions, &(is_map(&1) and &1["type"] == "QuotaClamped"))

    %{
      type: get_in(object, ["spec", "type"]),
      ready: ready(ready),
      reason: ready && ready["reason"],
      message: ready && ready["message"],
      clamped: clamped(clamped),
      deleting: is_map_key(object["metadata"] || %{}, "deletionTimestamp")
    }
  end

  defp clamped(%{"status" => "True", "message" => message}) when is_binary(message), do: message
  defp clamped(_none), do: nil

  defp ready(%{"status" => "True"}), do: true
  defp ready(%{"status" => "False"}), do: false
  defp ready(_none), do: :unknown
end

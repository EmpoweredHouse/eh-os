defmodule Ehos.Operator.DeploymentController.Target do
  @moduledoc """
  Finds where a deployment goes: the operator's settings, its environment's namespace, which must
  be the operator's and hold its copy of the pull credential, and its environment's type (D-98,
  D-143).
  """

  import Ehos.Operator.DeploymentController.Objects, only: [describe: 1]

  alias Ehos.Operator.DeploymentController.Objects
  alias Ehos.Operator.{Environment, Kube, Settings, Workload}

  @doc "The operator's settings for every environment (`Ehos.Operator.Environment`)."
  @spec settings() :: {:ok, Environment.t()} | Objects.error()
  def settings do
    case Settings.current().environment() do
      %Environment{} = settings -> {:ok, settings}
      nil -> {:error, "NotConfigured", "The operator has no settings for deployments."}
    end
  end

  @doc """
  Answers the uid of `environment`'s namespace once it is ready for a deployment.

  The environment's namespace is the operator's, made for the environment's object of today, and
  not being deleted, and it holds the operator's copy of the pull credential when the installation
  has one: a pod made before the copy cannot pull, and a workload's first rollout would stall on
  it (#224). Its uid names the environment's addresses (D-117, #828).
  """
  @spec environment(K8s.Conn.t(), String.t(), Environment.t()) ::
          {:ok, String.t()} | Objects.error()
  def environment(conn, environment, settings) do
    namespace = Environment.namespace_name(environment)

    case Kube.current().get(conn, "v1", "Namespace", nil, namespace) do
      {:ok, existing} ->
        usable(conn, environment, existing, settings, object_uid(conn, environment))

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's namespace #{namespace} is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", describe(reason)}
    end
  end

  # D-170: a namespace an earlier object of the environment's name left is not its namespace, and
  # the operator deletes it once no deployment made before today's object names the environment.
  # With no object found, the name decides, as `typed/2` lets such a deployment through.
  defp object_uid(conn, environment) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosEnvironment",
           Ehos.Cluster.namespace(),
           environment
         ) do
      {:ok, object} ->
        {:ok, object["metadata"]["uid"]}

      {:error, :not_found} ->
        :none

      {:error, reason} ->
        {:error, "EnvironmentNotReady", "EhosEnvironment #{environment}: #{describe(reason)}"}
    end
  end

  defp usable(_conn, _environment, _existing, _settings, {:error, _reason, _message} = error),
    do: error

  defp usable(conn, environment, existing, settings, uid) do
    namespace = existing["metadata"]["name"]

    cond do
      not namespace_of?(existing, environment, uid) ->
        {:error, "EnvironmentNotReady", "The namespace #{namespace} is not the environment's."}

      is_map_key(existing["metadata"], "deletionTimestamp") ->
        {:error, "EnvironmentNotReady", "The namespace #{namespace} is being deleted."}

      true ->
        pulled(conn, environment, existing, settings)
    end
  end

  defp namespace_of?(existing, environment, {:ok, uid}),
    do: Environment.ours?(existing, environment, uid)

  defp namespace_of?(existing, environment, :none), do: Environment.ours?(existing, environment)

  @doc """
  Answers `workload` with its environment's type.

  The environment's type, read from its EhosEnvironment, never the deployment's spec, which its
  pods' PriorityClass follows (D-143, #1039); one not found names no class. D-98's second check
  too: the governance plane seeds in an ephemeral environment only, and the operator refuses a
  seed anywhere else, should a spec that asks for one reach another. One that says nothing, or is
  not found, is not ephemeral; an environment's type does not change.
  """
  @spec typed(K8s.Conn.t(), Workload.t()) :: {:ok, Workload.t()} | Objects.error()
  def typed(conn, %Workload{environment: environment} = workload) do
    case {ephemeral(conn, environment), workload.seed} do
      {:ephemeral, _seed} ->
        {:ok, of_type(workload, :ephemeral)}

      {:not_ephemeral, nil} ->
        {:ok, of_type(workload, :production)}

      {:not_ephemeral, _seed} ->
        {:error, "SeedRefused",
         "The deployment asks to be seeded in #{environment}, which is not ephemeral: " <>
           "only an ephemeral environment is seeded."}

      {:not_found, nil} ->
        {:ok, workload}

      {:not_found, _seed} ->
        {:error, "SeedRefused",
         "The deployment asks to be seeded in #{environment}, whose EhosEnvironment is not found."}

      {{:error, reason}, _seed} ->
        {:error, "EnvironmentNotReady", "EhosEnvironment #{environment}: #{describe(reason)}"}
    end
  end

  defp of_type(workload, type) do
    binding = workload.binding && %{workload.binding | environment_type: type}
    %{workload | environment_type: type, binding: binding}
  end

  defp pulled(conn, environment, %{"metadata" => metadata}, settings) do
    with :ok <- pull_copy(conn, environment, metadata["name"], settings),
         do: {:ok, metadata["uid"]}
  end

  defp pull_copy(_conn, _environment, _namespace, %Environment{pull_credential: nil}), do: :ok

  defp pull_copy(conn, environment, namespace, %Environment{}) do
    secret = Environment.pull_secret_name()

    case Kube.current().get(conn, "v1", "Secret", namespace, secret) do
      {:ok, copy} ->
        if Environment.ours?(copy, environment),
          do: :ok,
          else:
            {:error, "EnvironmentNotReady",
             "#{secret} in #{namespace} is not the operator's copy of the pull credential: " <>
               "once nothing else pulls with it, delete it, and the operator writes its own."}

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's copy of the pull credential, #{secret}, is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", "#{secret} in #{namespace}: #{describe(reason)}"}
    end
  end

  @doc """
  Whether the environment's object says it is ephemeral (D-98, D-100): what the operator asks
  before it drops data or seeds, so that only an environment that says so is either.
  """
  @spec ephemeral(K8s.Conn.t(), String.t()) ::
          :ephemeral | :not_ephemeral | :not_found | {:error, Kube.error()}
  def ephemeral(conn, environment) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosEnvironment",
           Ehos.Cluster.namespace(),
           environment
         ) do
      {:ok, %{"spec" => %{"type" => "ephemeral"}}} -> :ephemeral
      {:ok, _not_ephemeral} -> :not_ephemeral
      {:error, :not_found} -> :not_found
      {:error, reason} -> {:error, reason}
    end
  end
end

defmodule Ehos.Cluster do
  @moduledoc """
  EHOS's objects in the Kubernetes API: the contract between the governance plane, which writes
  them, and the operator, which realises them (D-23, D-28).

  Three kinds, all namespaced in `ehos-system`, in the group `ehos.empowered.house`:

    * `EhosEnvironment` — a separate instance of the platform (`Ehos.Cluster.V1Alpha1.EhosEnvironment`)
    * `EhosApplication` — a workload EHOS knows about (`Ehos.Cluster.V1Alpha1.EhosApplication`)
    * `EhosDeployment` — one application's image, by digest, in one environment
      (`Ehos.Cluster.V1Alpha1.EhosDeployment`)

  The governance plane writes `spec`; the operator writes `status`. The YAML the distribution
  installs is generated from these definitions by `mix ehos.gen.crds`.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [V1Alpha1.EhosApplication, V1Alpha1.EhosDeployment, V1Alpha1.EhosEnvironment]

  alias Bonny.API.CRD
  alias Ehos.Cluster.V1Alpha1

  @group "ehos.empowered.house"

  @doc "The API group of every EHOS object."
  @spec group() :: String.t()
  def group, do: @group

  @doc "The namespace every EHOS object lives in (D-28)."
  @spec namespace() :: String.t()
  def namespace, do: "ehos-system"

  @doc """
  The namespace the operator realises the environment `name` in (D-55). An environment's name has
  at most 54 characters, so that this is a DNS label of at most 63.

      iex> Ehos.Cluster.environment_namespace("production")
      "ehos-env-production"
  """
  @spec environment_namespace(String.t()) :: String.t()
  def environment_namespace(name), do: "ehos-env-" <> name

  @doc "The custom resource definitions for every EHOS kind, in a stable order."
  @spec crds() :: [CRD.t()]
  def crds do
    [
      crd("EhosEnvironment", ["ehosenv"], V1Alpha1.EhosEnvironment),
      crd("EhosApplication", ["ehosapp"], V1Alpha1.EhosApplication),
      crd("EhosDeployment", ["ehosdeploy"], V1Alpha1.EhosDeployment)
    ]
  end

  @doc """
  The manifest of each custom resource definition, as the distribution installs it.

  Every definition is labelled as part of EHOS and kept by Helm when the chart is uninstalled:
  deleting a definition deletes every object of its kind (D-30).
  """
  @spec manifests() :: [map()]
  def manifests do
    for crd <- crds() do
      crd
      |> CRD.to_manifest()
      # `kubectl get ehos` lists every kind. Set here because bonny's CRD type has no categories.
      |> put_in([:spec, :names, :categories], ["ehos"])
      |> put_in([:metadata, :labels], %{"app.kubernetes.io/part-of" => "ehos"})
      |> put_in([:metadata, :annotations], %{"helm.sh/resource-policy" => "keep"})
    end
  end

  @typedoc """
  How a node reaches the Kubernetes API: the pod's own service account, in the cluster, or a
  kubeconfig file and one of its contexts, in development.
  """
  @type connection :: :service_account | {:kubeconfig, Path.t(), String.t()}

  @doc """
  A connection to the Kubernetes API, built from the pod's service account or a kubeconfig file.
  Nothing here contacts the API server: a cluster that cannot be reached shows up at the first call.
  """
  @spec connect(connection()) :: {:ok, K8s.Conn.t()} | {:error, String.t()}
  def connect(:service_account) do
    K8s.Conn.from_service_account()
    |> connected("the pod's service account (is it in a cluster?)")
  end

  def connect({:kubeconfig, path, context}) do
    K8s.Conn.from_file(Path.expand(path), context: context)
    |> connected("#{path}, context #{context}")
  end

  defp connected({:ok, conn}, _source), do: {:ok, conn}

  defp connected({:error, reason}, source),
    do: {:error, "cannot connect to Kubernetes through #{source}: #{inspect(reason)}"}

  @typedoc "Why a call failed: the API server's reason, or `:timeout`."
  @type error ::
          :not_found
          | :already_exists
          | :conflict
          | {:forbidden, String.t()}
          | {:invalid, String.t()}
          | :timeout
          | term()

  @doc """
  Runs `operation` against the API through `conn`, and answers within `timeout` milliseconds or
  with `{:error, :timeout}`: the `k8s` library sets no timeout of its own, so the request runs in a
  task that is killed when the time is up.

  A `get` or `list` answers `{:ok, object}`, any other verb `:ok`. The API server's reasons that a
  caller acts on are atoms; a refusal keeps the API server's message. The task is linked to the
  caller, so whatever `k8s` raises or exits with inside it is caught there and returned as an
  error, rather than taking the caller down with it.
  """
  @spec run(K8s.Conn.t(), K8s.Operation.t(), pos_integer()) ::
          :ok | {:ok, map()} | {:error, error()}
  def run(conn, %K8s.Operation{} = operation, timeout) do
    task = Task.async(fn -> contained(fn -> K8s.Client.run(conn, operation) end) end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result(operation.verb, result)
      nil -> {:error, :timeout}
    end
  end

  defp contained(call) do
    call.()
  rescue
    exception -> {:error, exception}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp result(verb, {:ok, object}) when verb in [:get, :list], do: {:ok, object}
  defp result(_verb, {:ok, _object}), do: :ok
  defp result(_verb, {:error, %K8s.Client.APIError{} = error}), do: {:error, reason(error)}
  defp result(_verb, {:error, reason}), do: {:error, reason}

  defp reason(%{reason: "NotFound"}), do: :not_found
  defp reason(%{reason: "AlreadyExists"}), do: :already_exists
  defp reason(%{reason: "Conflict"}), do: :conflict
  defp reason(%{reason: "Forbidden", message: message}), do: {:forbidden, message}
  defp reason(%{reason: "Invalid", message: message}), do: {:invalid, message}
  defp reason(error), do: error

  @doc "Describes a failure `run/3` returned, for a log line or a condition's message."
  @spec describe(error()) :: String.t()
  def describe({:forbidden, message}), do: message
  def describe({:invalid, message}), do: message
  def describe(:timeout), do: "the Kubernetes API did not answer in time"
  def describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  def describe(%{__exception__: true} = exception), do: Exception.message(exception)
  def describe({:exit, reason}), do: "the Kubernetes client stopped: " <> inspect(reason)
  def describe(reason), do: inspect(reason)

  defp crd(kind, short_names, version) do
    %CRD{
      group: @group,
      scope: :Namespaced,
      names: CRD.kind_to_names(kind, short_names),
      versions: [version]
    }
  end
end

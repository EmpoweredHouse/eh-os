defmodule Ehos.Operator.DeploymentController.Objects do
  @moduledoc """
  Holds what the parts of `Ehos.Operator.DeploymentController` share: the calls to the Kubernetes
  API, each failing with the condition's reason and message the pass stops at; `deployment/2`, the
  read of the workload's `Deployment`, which fails with the API server's reason; `each/2`, which
  stops at the first step that fails; `certificate_removed/5`, which removes an `Ingress`'s
  certificate Secret; the application an object's label names; and `describe/1`, which says what
  the API server answered.
  """

  alias Ehos.Operator.{Binding, Kube, Workload}

  @typedoc "Where a pass stops: the condition's reason, and its message."
  @type error :: {:error, reason :: String.t(), message :: String.t()}

  @typedoc "A step of a pass."
  @type result :: :ok | error()

  @doc "Applies `manifest` server-side; a failure is `reason`."
  @spec applied(K8s.Conn.t(), map(), String.t()) :: result()
  def applied(conn, manifest, reason) do
    case Kube.current().apply(conn, manifest) do
      :ok ->
        :ok

      {:error, error} ->
        {:error, reason,
         "#{manifest["kind"]} #{manifest["metadata"]["name"]}: #{describe(error)}"}
    end
  end

  @doc "Deletes an object, which counts as done when it is already gone; a failure is `reason`."
  @spec deleted(K8s.Conn.t(), String.t(), String.t(), String.t() | nil, String.t(), String.t()) ::
          result()
  def deleted(conn, api_version, kind, namespace, name, reason) do
    case Kube.current().delete(conn, api_version, kind, namespace, name) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, error} -> {:error, reason, "#{kind} #{name}: #{describe(error)}"}
    end
  end

  @doc "The objects of a kind in `namespace` that carry `labels`; a failure is `reason`."
  @spec listed(K8s.Conn.t(), String.t(), String.t(), String.t(), map(), String.t()) ::
          {:ok, [map()]} | error()
  def listed(conn, api_version, kind, namespace, labels, reason) do
    case Kube.current().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} -> {:ok, objects}
      {:error, error} -> {:error, reason, "Listing #{kind} in #{namespace}: #{describe(error)}"}
    end
  end

  @doc "Runs `fun` on each item in turn, stopping at the first that does not answer `:ok`."
  @spec each(Enumerable.t(), (term() -> :ok | other)) :: :ok | other when other: term()
  def each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  Removes the certificate's Secret of an `Ingress` named `name`; for another kind, nothing.
  """
  @spec certificate_removed(K8s.Conn.t(), String.t(), String.t(), String.t(), String.t()) ::
          result()
  def certificate_removed(conn, "Ingress", namespace, name, reason),
    do: deleted(conn, "v1", "Secret", namespace, Workload.tls_secret_name(name), reason)

  def certificate_removed(_conn, _kind, _namespace, _name, _reason), do: :ok

  @doc "The workload's `Deployment`, or nil when there is none yet; a failure is the API server's."
  @spec deployment(K8s.Conn.t(), Workload.t() | Workload.names()) ::
          {:ok, map() | nil} | {:error, Kube.error()}
  def deployment(conn, workload) do
    case Kube.current().get(
           conn,
           "apps/v1",
           "Deployment",
           Workload.namespace(workload),
           workload.application
         ) do
      {:ok, deployment} -> {:ok, deployment}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "The names of `manifests`."
  @spec object_names([map()]) :: [String.t()]
  def object_names(manifests), do: Enum.map(manifests, & &1["metadata"]["name"])

  @doc "Whether `object` carries the application label of `workload`'s application."
  @spec ours?(map(), %{required(:application) => String.t(), optional(atom()) => term()}) ::
          boolean()
  def ours?(object, workload), do: application_of(object) == workload.application

  @doc "The application `object`'s label names, or nil."
  @spec application_of(map()) :: String.t() | nil
  def application_of(object),
    do: get_in(object, ["metadata", "labels", Binding.application_label()])

  @doc "What a reason the API server gave says, for a message (`Ehos.Cluster.describe/1`)."
  @spec describe(Kube.error()) :: String.t()
  def describe(reason), do: Ehos.Cluster.describe(reason)
end

defmodule Ehos.DataAccess.Cluster do
  @moduledoc """
  The governance plane's side of a person's database session in the cluster (D-171): it writes an
  `EhosSession` in `ehos-system`, moves its end to now, deletes it, lists them, and watches them
  for what the operator reports in their status. It writes nothing else, which is all its `Role`
  allows, and an admission policy bounds what it may write
  (`deploy/charts/ehos/templates/governance-admission.yaml`).

  A behaviour, so the decisions and their tests need no cluster (`Ehos.DataAccess.ClusterMock` in
  tests). The implementation is `Ehos.DataAccess.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.DataAccess.Cluster, impl: …` (D-160). Every call but the watch answers
  within `timeout/0`.
  """

  @typedoc "What an `EhosSession`'s spec says, as `Ehos.Cluster.V1Alpha1.EhosSession` defines it."
  @type spec :: %{required(String.t()) => String.t()}

  @doc """
  Creates the `EhosSession` named `name` with `spec`. `{:error, :already_exists}` when an object
  of that name is there.
  """
  @callback create_session(name :: String.t(), spec()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  Moves the end of the `EhosSession` named `name` to `at`, which the kind takes only earlier than
  it was. `:ok` when it is gone.
  """
  @callback end_session(name :: String.t(), at :: DateTime.t()) ::
              :ok | {:error, Ehos.Cluster.error()}

  @doc "Deletes the `EhosSession` named `name`. `:ok` when it is already gone."
  @callback delete_session(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "Every `EhosSession` in `ehos-system`, as the API server returns them. One request."
  @callback list_sessions() :: {:ok, [map()]} | {:error, Ehos.Cluster.error()}

  @doc """
  Watches the `EhosSession`s in `ehos-system` from a process it starts linked to the caller, which
  sends the caller `{:ehos_session, type, object}` for each change: `type` is `"ADDED"`,
  `"MODIFIED"` or `"DELETED"`. The process ends when the watch cannot go on.
  """
  @callback watch_sessions(receiver :: pid()) :: {:ok, pid()} | {:error, Ehos.Cluster.error()}

  @doc """
  Asks the API server who `token`, a projected service-account token, belongs to, for
  `audience` (a `TokenReview`): the service account's user name, such as
  `system:serviceaccount:ehos-system:ehos-gateway`. `{:error, :unauthenticated}` when the API
  server does not take it for that audience, as when its pod is gone (D-149).
  """
  @callback review_token(token :: String.t(), audience :: String.t()) ::
              {:ok, String.t()} | {:error, :unauthenticated | Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DataAccess.ClusterImpl do
  @moduledoc """
  `Ehos.DataAccess.Cluster` through the Kubernetes API, as the governance plane's own service
  account, or a kubeconfig context in development: the connection `Ehos.Environments.Cluster` is
  configured with.
  """

  @behaviour Ehos.DataAccess.Cluster

  require Logger

  alias Ehos.Cluster.Client
  alias Ehos.DataAccess.Cluster
  alias Ehos.Environments.Cluster, as: EnvironmentsCluster

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"

  @impl true
  def create_session(name, spec) do
    K8s.Client.create(%{
      "apiVersion" => @api_version,
      "kind" => "EhosSession",
      "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
      "spec" => spec
    })
    |> run()
  end

  @impl true
  def end_session(name, %DateTime{} = at) do
    K8s.Client.patch(
      %{
        "apiVersion" => @api_version,
        "kind" => "EhosSession",
        "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
        "spec" => %{"end" => DateTime.to_iso8601(DateTime.truncate(at, :second))}
      },
      :merge
    )
    |> run()
    |> gone_is_ok()
  end

  @impl true
  def delete_session(name) do
    K8s.Client.delete(@api_version, "EhosSession",
      namespace: Ehos.Cluster.namespace(),
      name: name
    )
    |> run()
    |> gone_is_ok()
  end

  @impl true
  def list_sessions do
    operation = K8s.Client.list(@api_version, "EhosSession", namespace: Ehos.Cluster.namespace())

    with {:ok, conn} <- EnvironmentsCluster.conn() do
      conn |> Client.current().read(operation, Cluster.timeout()) |> Ehos.Cluster.items()
    end
  end

  @impl true
  def watch_sessions(receiver) when is_pid(receiver) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      {:ok, spawn_link(fn -> watched(conn, receiver) end)}
    end
  end

  # `k8s`'s watch starts again by itself when the API server ends a request, and from a new list
  # when its version is too old; anything else ends this process, and its owner starts another.
  defp watched(conn, receiver) do
    operation = K8s.Client.watch(@api_version, "EhosSession", namespace: Ehos.Cluster.namespace())

    case K8s.Client.stream(conn, operation) do
      {:ok, events} ->
        Enum.each(events, &sent(receiver, &1))

      {:error, reason} ->
        Logger.warning("Watching the sessions failed: #{Ehos.Cluster.describe(reason)}")
    end
  end

  defp sent(receiver, %{"type" => type, "object" => %{} = object})
       when type in ["ADDED", "MODIFIED", "DELETED"],
       do: send(receiver, {:ehos_session, type, object})

  defp sent(_receiver, _event), do: :ok

  defp run(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      Client.current().run(conn, operation, Cluster.timeout())
    end
  end

  @impl true
  def review_token(token, audience) do
    review = %{
      "apiVersion" => "authentication.k8s.io/v1",
      "kind" => "TokenReview",
      "spec" => %{"token" => token, "audiences" => [audience]}
    }

    # A review has no name: the API server keeps nothing of it.
    K8s.Operation.build(:create, "authentication.k8s.io/v1", "TokenReview", [], review)
    |> submitted()
    |> reviewed(audience)
  end

  defp reviewed(
         {:ok,
          %{
            "status" => %{
              "authenticated" => true,
              "user" => %{"username" => username},
              "audiences" => audiences
            }
          }},
         audience
       )
       when is_binary(username) and is_list(audiences) do
    if audience in audiences, do: {:ok, username}, else: {:error, :unauthenticated}
  end

  defp reviewed({:ok, _not_authenticated}, _audience), do: {:error, :unauthenticated}
  defp reviewed({:error, _reason} = error, _audience), do: error

  defp submitted(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      Client.current().submit(conn, operation, Cluster.timeout())
    end
  end

  defp gone_is_ok({:error, :not_found}), do: :ok
  defp gone_is_ok(result), do: result
end

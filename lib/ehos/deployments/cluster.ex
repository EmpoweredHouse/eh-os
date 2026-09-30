defmodule Ehos.Deployments.Cluster do
  @moduledoc """
  The governance plane's side of a deployment in the cluster: it writes the `EhosApplication` and
  `EhosDeployment` objects a deployment decision makes, and reads a deployment's object back
  (D-28, D-55). It writes EHOS objects in `ehos-system` and nothing else, which is all its `Role`
  allows. The operator never reads a manifest: what it needs of one is copied into the spec here.

  A behaviour, so the decisions and their tests need no cluster (`Ehos.Deployments.ClusterMock` in
  tests). The implementation is `Ehos.Deployments.Cluster.Kubernetes`, chosen with
  `config :ehos, :deployments_cluster`. Every call answers within `timeout/0`: they are made while
  a person waits, inside a decision's transaction.
  """

  alias Ehos.Applications.EhosYaml

  @typedoc """
  What an `EhosDeployment`'s spec says, as the governance plane decided it: the application and
  environment, the image by digest, what it serves and which of it EHOS exposes, where it is
  probed, the migrate command, and the data binding, or nil when it needs no database.
  """
  @type deployment :: %{
          application: String.t(),
          environment: String.t(),
          image: String.t(),
          runtime: EhosYaml.t(),
          data: %{resource: String.t(), schema: String.t()} | nil
        }

  @doc "Writes the application's object, creating it or making it equal to what EHOS knows."
  @callback apply_application(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "Writes the deployment's object, `<application>-<environment>`, with `spec/1`'s spec."
  @callback apply_deployment(deployment()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  The spec of the deployment's object, `<application>-<environment>`, or `{:error, :not_found}`:
  how a write that timed out is confirmed.
  """
  @callback deployment_spec(name :: String.t()) :: {:ok, map()} | {:error, Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @doc "The implementation configured for this node."
  @spec impl() :: module()
  def impl,
    do: Application.get_env(:ehos, :deployments_cluster, Ehos.Deployments.Cluster.Kubernetes)

  @doc "The name of a deployment's object: `<application>-<environment>`."
  @spec name(String.t(), String.t()) :: String.t()
  def name(application, environment), do: "#{application}-#{environment}"

  @doc """
  The `EhosDeployment` spec for `deployment` (D-55): every entry the manifest serves, exposed as
  the developer asked, since every environment in Stage 5 allows exposure; the health port and
  paths; the migrate command when there is a database to migrate; and the data binding.
  """
  @spec spec(deployment()) :: map()
  def spec(%{runtime: %EhosYaml{} = runtime} = deployment) do
    %{
      "application" => deployment.application,
      "environment" => deployment.environment,
      "image" => deployment.image,
      "serves" =>
        for serve <- runtime.serves do
          %{"name" => serve.name, "port" => serve.port, "public" => serve.public}
        end,
      "health" => %{
        "port" => runtime.health.port,
        "ready" => runtime.health.ready,
        "live" => runtime.health.live
      }
    }
    |> put_data(deployment.data, runtime.database)
  end

  defp put_data(spec, nil, _database), do: spec

  defp put_data(spec, data, database) do
    spec = Map.put(spec, "data", %{"resource" => data.resource, "schema" => data.schema})

    case database do
      %EhosYaml.Database{migrate: [_command | _args] = migrate} ->
        Map.put(spec, "migrate", migrate)

      _none ->
        spec
    end
  end
end

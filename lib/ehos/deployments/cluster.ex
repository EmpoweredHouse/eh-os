defmodule Ehos.Deployments.Cluster do
  @moduledoc """
  The governance plane's side of a deployment in the cluster: it writes the `EhosApplication` and
  `EhosDeployment` objects a deployment decision makes, and reads them back (D-28, D-55, D-65).
  It writes EHOS objects in `ehos-system` and nothing else, which is all its `Role` allows. The
  operator never reads a manifest: what it needs of one is copied into the spec here.

  A behaviour, so the decisions and their tests need no cluster (`Ehos.Deployments.ClusterMock` in
  tests). The implementation is `Ehos.Deployments.Cluster.Kubernetes`, chosen with
  `config :ehos, :deployments_cluster`. Every call answers within `timeout/0`: they are made while
  a person waits, once the decision has committed, or by the poller, every few seconds.
  """

  alias Ehos.Applications.EhosYaml

  @typedoc """
  What an `EhosDeployment`'s spec says, as the governance plane decided it: the application and
  environment, the image by digest, what it serves and which of it EHOS exposes, where it is
  probed, the migrate command, and the data binding, or nil when it needs no database; and, in an
  ephemeral environment only, the seed profile its application's seed runs with (D-98), nil when
  its template named none. Without `seed`, nothing is seeded, whatever the manifest says. `secrets`
  are the secrets the manifest declares, each resolved to a path and a version (D-99).
  """
  @type deployment :: %{
          application: String.t(),
          environment: String.t(),
          image: String.t(),
          runtime: EhosYaml.t(),
          data: %{resource: String.t(), schema: String.t(), reclaim: boolean()} | nil,
          seed: %{profile: String.t() | nil} | nil,
          secrets: [Ehos.Secrets.resolved()]
        }

  @doc "Writes the application's object, creating it or making it equal to what EHOS knows."
  @callback apply_application(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  Writes the deployment's object, `<application>-<environment>` as the spec names them, with
  `spec`, which `spec/2` made.
  """
  @callback apply_deployment(spec :: map()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  The spec of the deployment's object, `<application>-<environment>`, or `{:error, :not_found}`:
  how a write that timed out is confirmed.
  """
  @callback deployment_spec(name :: String.t()) :: {:ok, map()} | {:error, Ehos.Cluster.error()}

  @doc """
  Every `EhosDeployment` in `ehos-system`, as the API server returns it, by name: what the poller
  compares the deployments' rows with (D-65). One request.
  """
  @callback deployment_objects() :: {:ok, %{String.t() => map()}} | {:error, Ehos.Cluster.error()}

  @doc """
  Deletes the deployment's object, `<application>-<environment>`, whose finalizer holds it until the
  operator has removed what it made, and dropped its data where its spec asks (D-100). `:ok` when
  it is already gone.
  """
  @callback delete_deployment(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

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
  The `EhosDeployment` spec for `deployment` (D-55), decided as the deployment with the id `id`:
  every entry the manifest serves, exposed as the developer asked, since every environment in
  Stage 5 allows exposure; the health port and paths; the migrate command when there is a database
  to migrate; the seed command, with its profile, when the manifest declares one and `deployment`
  may be seeded, which only one in an ephemeral environment may (D-98); the data binding; `signIn` when the manifest declares `sign_in` (D-69), with the
  other applications it names, sorted; `people: read` when its `needs` asks to read the people
  (D-81), and the operator gives the workload a client key for either; `compute`, the CPU and
  memory it asks for, the keys it names (D-143); `egress`, the hosts outside
  the installation it names, each with its port, sorted (D-135); and `secrets`, each secret
  the manifest declares with the path and version it resolved to and whether it is pinned, sorted
  by name (D-99), which the operator reads and gives the workload. Never a value.
  `deployment` is the id, which the operator reports its status under and ignores when it builds
  the workload (D-65).
  """
  @spec spec(deployment(), Ecto.UUID.t()) :: map()
  def spec(%{runtime: %EhosYaml{} = runtime} = deployment, id) when is_binary(id) do
    %{
      "application" => deployment.application,
      "environment" => deployment.environment,
      "deployment" => id,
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
    |> put_data(deployment.data, runtime.database, deployment.seed)
    |> put_sign_in(runtime.sign_in)
    |> put_people(runtime.people)
    |> put_mail(runtime.mail)
    |> put_compute(runtime.compute)
    |> put_egress(runtime.egress)
    |> put_secrets(Map.get(deployment, :secrets, []))
  end

  @doc """
  `spec` with `secrets`, each resolved (D-99), sorted by name, in place of those it had; without
  the key when there are none.
  """
  @spec put_secrets(map(), [Ehos.Secrets.resolved()]) :: map()
  def put_secrets(spec, []), do: Map.delete(spec, "secrets")

  def put_secrets(spec, secrets) do
    Map.put(
      spec,
      "secrets",
      for secret <- Enum.sort_by(secrets, & &1.name) do
        %{
          "name" => secret.name,
          "path" => secret.path,
          "version" => secret.version,
          "versionId" => secret.version_id,
          "pinned" => secret.pinned
        }
      end
    )
  end

  # D-135: the hosts the workload reaches, through the proxy the operator gives it.
  defp put_egress(spec, []), do: spec

  defp put_egress(spec, egress) do
    hosts = for host <- egress, do: %{"host" => host.host, "port" => host.port}
    Map.put(spec, "egress", Enum.sort_by(hosts, &{&1["host"], &1["port"]}))
  end

  # D-81: the workload asks to read the people; the operator gives it a client key for it.
  defp put_people(spec, nil), do: spec
  defp put_people(spec, :read), do: Map.put(spec, "people", "read")

  # D-140: the mail the workload asks to send; the operator gives it a client key for it, and it
  # sends only as far as a mail agreement allows (`Ehos.Mail.Agreements.sending/2`).
  defp put_mail(spec, nil), do: spec

  defp put_mail(spec, %EhosYaml.Mail{level: level, reply_domains: domains}) do
    mail = %{"level" => Atom.to_string(level)}
    mail = if domains == [], do: mail, else: Map.put(mail, "replyDomains", Enum.sort(domains))
    Map.put(spec, "mail", mail)
  end

  # D-143: the CPU and memory the workload asks for; the operator writes them into its containers.
  defp put_compute(spec, nil), do: spec

  defp put_compute(spec, %EhosYaml.Compute{cpu: cpu, memory: memory}) do
    compute =
      %{"cpu" => cpu, "memory" => memory} |> Map.reject(fn {_key, value} -> is_nil(value) end)

    Map.put(spec, "compute", compute)
  end

  defp put_sign_in(spec, nil), do: spec

  defp put_sign_in(spec, %EhosYaml.SignIn{applications: applications}),
    do: Map.put(spec, "signIn", %{"applications" => Enum.sort(applications)})

  defp put_data(spec, nil, _database, _seed), do: spec

  defp put_data(spec, data, database, seed) do
    # D-100: an ephemeral environment's data goes with its deployment; production's never does.
    reclaim = if Map.get(data, :reclaim), do: %{"reclaim" => "delete"}, else: %{}

    spec =
      Map.put(
        spec,
        "data",
        Map.merge(%{"resource" => data.resource, "schema" => data.schema}, reclaim)
      )

    spec
    |> put_migrate(database)
    |> put_seed(database, seed)
  end

  defp put_migrate(spec, %EhosYaml.Database{migrate: [_command | _args] = migrate}),
    do: Map.put(spec, "migrate", migrate)

  defp put_migrate(spec, _none), do: spec

  # D-98: only a deployment that may be seeded is, and a production one never may.
  defp put_seed(spec, %EhosYaml.Database{seed: [_command | _args] = command}, %{profile: profile}) do
    seed =
      if profile, do: %{"command" => command, "profile" => profile}, else: %{"command" => command}

    Map.put(spec, "seed", seed)
  end

  defp put_seed(spec, _database, _seed), do: spec
end

defmodule Ehos.Deployments.Cluster do
  @moduledoc """
  Writes the `EhosApplication` and `EhosDeployment` objects a deployment decision makes, and reads
  them back: the governance plane's side of a deployment in the cluster (D-55). It writes EHOS
  objects in `ehos-system` and nothing else, which is all its `Role` allows. The operator never
  reads a manifest: what it needs of one is copied into the spec here.

  A behaviour, so the decisions and their tests need no cluster (`Ehos.Deployments.ClusterMock` in
  tests). The implementation is `Ehos.Deployments.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.Deployments.Cluster, impl: …` (D-160). Every call answers within
  `timeout/0`: they are made while a person waits, once the decision has committed, or by the
  poller, every few seconds.
  """

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest.{Publication, Subscription}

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
          data:
            %{
              required(:resource) => String.t(),
              required(:schema) => String.t(),
              required(:reclaim) => boolean(),
              optional(:ready) => boolean(),
              optional(:location) => map() | nil
            }
            | nil,
          seed: %{profile: String.t() | nil} | nil,
          secrets: [Ehos.Secrets.resolved()],
          publishes: [Publication.t()],
          subscribes: [Subscription.t()]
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
  The `DataReady` condition of the deployment's object, `<application>-<environment>`, as the
  operator wrote it, or nil when it has none: why a deployment waits for its data, which the
  console says (D-170).
  """
  @callback deployment_data_ready(name :: String.t()) ::
              {:ok, map() | nil} | {:error, Ehos.Cluster.error()}

  @doc """
  Every `EhosDeployment` in `ehos-system`, as the API server returns it, by name: what the poller
  compares the deployments' rows with (D-65). One request.
  """
  @callback deployment_objects() ::
              {:ok, %{optional(String.t()) => map()}} | {:error, Ehos.Cluster.error()}

  @doc """
  Deletes the deployment's object, `<application>-<environment>`, whose finalizer holds it until the
  operator has removed what it made, and dropped its data where its spec asks (D-100). `:ok` when
  it is already gone.
  """
  @callback delete_deployment(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc "The name of a deployment's object: `<application>-<environment>`."
  @spec name(String.t(), String.t()) :: String.t()
  def name(application, environment), do: "#{application}-#{environment}"

  # #2477: the fields of a deployment's spec that the governance plane adds to the decision, and
  # compares with what its object carries on every pass.
  @added ["domains", "calls", "callers", "subscribes"]

  @doc """
  The annotation of a deployment's object that holds `written/1` of what the governance plane last
  wrote there (#2477).
  """
  @spec written_annotation() :: String.t()
  def written_annotation, do: "#{Ehos.Cluster.group()}/written"

  @doc """
  A digest of what `spec` adds to its decision: its mapped domains, its service agreements and its
  subscriptions with their grants' times. The same fields give the same digest, whatever the order
  of their keys.
  """
  @spec written(map()) :: String.t()
  def written(spec) do
    spec
    |> Map.take(@added)
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  @doc "What `spec` adds to its decision, as `written/1` takes it."
  @spec added(map()) :: map()
  def added(spec), do: Map.take(spec, @added)

  @doc """
  The `EhosDeployment` spec for `deployment` (D-55), decided as the deployment with the id `id`:
  every entry the manifest serves, exposed as the developer asked, since every environment in
  Stage 5 allows exposure; the health port and paths; the migrate command when there is a database
  to migrate; the seed command, with its profile, when the manifest declares one and `deployment`
  may be seeded, which only one in an ephemeral environment may (D-98); the data binding; `signIn` when the manifest declares `sign_in` (D-69), with the
  other applications it names, sorted; `people: read` when its `needs` asks to read the people
  (D-81), with `peopleAccess`, what it asks of them, when it asks in the form of `ehos.yaml/v9`
  (D-259), and the operator gives the workload a client key for either; `compute`, the CPU and
  memory it asks for, the keys it names (D-143); `egress`, the hosts outside
  the installation it names, each with its port, sorted (D-135); `services`, the utility services
  it asks for, by name, sorted (D-175); `publishes`, the integration events it publishes, each
  with the names of the fields it carries, and `subscribes`, those of other applications it
  subscribes to, each with the engine consumers that take it, both sorted (D-41, D-206), which the
  operator reads to give the application its streams, consumers and bus proxy; and `secrets`, each secret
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
    |> put_kind(runtime.kind)
    |> put_data(deployment.data, runtime.database, deployment.seed)
    |> put_sign_in(runtime.sign_in)
    |> put_people(runtime.people)
    |> put_mail(runtime.mail)
    |> put_compute(runtime.compute)
    |> put_egress(runtime.egress)
    |> put_services(runtime.services)
    |> put_publishes(Map.get(deployment, :publishes, []))
    |> put_subscribes(Map.get(deployment, :subscribes, []))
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

  # D-175 (#1599): a utility service's pods carry a label of their own and reach no other pod of
  # their environment. An application's spec says nothing, as before the kind was known.
  defp put_kind(spec, :service), do: Map.put(spec, "kind", "service")
  defp put_kind(spec, :application), do: spec

  # D-135: the hosts the workload reaches, through the proxy the operator gives it.
  defp put_egress(spec, []), do: spec

  defp put_egress(spec, egress) do
    hosts = for host <- egress, do: %{"host" => host.host, "port" => host.port}
    Map.put(spec, "egress", Enum.sort_by(hosts, &{&1["host"], &1["port"]}))
  end

  # D-41, D-206: what the bus proxy lets the application publish, by name with the fields each
  # carries, and the engine consumers the operator gives a durable consumer for each subscription.
  # The types stay in the version: the proxy checks a message's names, not its values.
  defp put_publishes(spec, []), do: spec

  defp put_publishes(spec, publishes) do
    events =
      for publication <- Enum.sort_by(publishes, & &1.name) do
        %{
          "name" => publication.name,
          "fields" => publication.fields |> Enum.map(& &1.name) |> Enum.sort()
        }
      end

    Map.put(spec, "publishes", events)
  end

  defp put_subscribes(spec, []), do: spec

  defp put_subscribes(spec, subscribes) do
    events =
      for subscription <- Enum.sort_by(subscribes, & &1.name) do
        %{"name" => subscription.name, "consumers" => Enum.sort(subscription.consumers)}
      end

    Map.put(spec, "subscribes", events)
  end

  @doc """
  `spec` with, beside each engine consumer of its subscriptions that `grants` has, since when its
  grant is in force (D-226): `subscribes[].granted[]`, each `consumer` and `since`, sorted by the
  consumer. `grants` is `Ehos.Applications.grants_in_force/1`'s for the deployment. A time is in
  whole seconds, in UTC, rounded up, so that the consumer never starts before its grant, and the
  later of the grant's and the one `carried`, the spec the object carries now, gives the consumer:
  the definition refuses a write that moves it earlier. An event with no time has no `granted`.
  """
  @spec put_granted(map(), %{{String.t(), String.t()} => DateTime.t()}, map() | nil) :: map()
  def put_granted(%{"subscribes" => [_ | _] = subscribes} = spec, grants, carried) do
    held = carried_times(carried)

    events =
      for %{"name" => event, "consumers" => consumers} = subscription <- subscribes do
        granted =
          for consumer <- Enum.sort(consumers),
              at = grants[{event, consumer}],
              do: %{"consumer" => consumer, "since" => since(at, held[{event, consumer}])}

        if granted == [],
          do: Map.delete(subscription, "granted"),
          else: Map.put(subscription, "granted", granted)
      end

    Map.put(spec, "subscribes", events)
  end

  def put_granted(spec, _grants, _carried), do: spec

  # The times the object carries, by event and engine consumer; one it cannot read is none.
  defp carried_times(%{"subscribes" => subscribes}) when is_list(subscribes) do
    for %{"name" => event, "granted" => granted} <- subscribes,
        is_list(granted),
        %{"consumer" => consumer, "since" => since} <- granted,
        is_binary(since),
        {:ok, at, _offset} <- [DateTime.from_iso8601(since)],
        into: %{},
        do: {{event, consumer}, at}
  end

  defp carried_times(_carried), do: %{}

  defp since(at, held) do
    at = whole_second(at)
    at = if held && DateTime.after?(held, at), do: whole_second(held), else: at
    DateTime.to_iso8601(at)
  end

  defp whole_second(at) do
    at = DateTime.shift_zone!(at, "Etc/UTC")

    case at.microsecond do
      {0, _precision} -> DateTime.truncate(at, :second)
      _fraction -> at |> DateTime.truncate(:second) |> DateTime.add(1)
    end
  end

  # D-175: the utility services the workload asks for, by name, sorted. The operator reads none of
  # them: it gives the address of those a service agreement lets it call, which the governance
  # plane adds as `calls` when it writes the object (`Ehos.Deployments.Calling`).
  defp put_services(spec, []), do: spec

  defp put_services(spec, services),
    do: Map.put(spec, "services", services |> Enum.map(& &1.name) |> Enum.sort())

  # D-81: the workload asks to read the people; the operator gives it a client key for it.
  defp put_people(spec, nil), do: spec
  defp put_people(spec, :read), do: Map.put(spec, "people", "read")

  # D-259: `people` still says that it asks at all, which is what gives it its key and its client.
  # Whatever opens the people by `people` alone must first look for `peopleAccess`, which narrows it.
  defp put_people(spec, %EhosYaml.People{list: list, capabilities: capabilities}) do
    access = %{"list" => Atom.to_string(list)}
    access = if capabilities == :check, do: Map.put(access, "capabilities", "check"), else: access
    Map.merge(spec, %{"people" => "read", "peopleAccess" => access})
  end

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

  defp put_compute(spec, %EhosYaml.Compute{} = compute),
    do: Map.put(spec, "compute", EhosYaml.Compute.to_map(compute))

  defp put_sign_in(spec, nil), do: spec

  defp put_sign_in(spec, %EhosYaml.SignIn{applications: applications}),
    do: Map.put(spec, "signIn", %{"applications" => Enum.sort(applications)})

  defp put_data(spec, nil, _database, _seed), do: spec

  defp put_data(spec, data, database, seed) do
    # D-100: an ephemeral environment's data goes with its deployment; production's never does.
    reclaim = if Map.get(data, :reclaim), do: %{"reclaim" => "delete"}, else: %{}
    # D-170: an earlier deployment had the binding's data ready, which still holds only where the
    # data is kept: one dropped with its deployment may be gone while its binding stays.
    ready =
      if Map.get(data, :ready) == true and Map.get(data, :reclaim) != true,
        do: %{"ready" => true},
        else: %{}

    spec =
      Map.put(
        spec,
        "data",
        Map.merge(
          %{"resource" => data.resource, "schema" => data.schema},
          Map.merge(reclaim, ready) |> Map.merge(location(data))
        )
      )

    spec
    |> put_migrate(database)
    |> put_seed(database, seed)
  end

  # D-196: the place the register resolved, which the operator compares with its settings.
  defp location(%{location: %{} = location}), do: %{"location" => location}
  defp location(_data), do: %{}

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

defmodule Ehos.Deployments.ClusterImpl do
  @moduledoc """
  `Ehos.Deployments.Cluster` through the Kubernetes API, as the governance plane's own service
  account in the cluster, or a kubeconfig context in development: the connection
  `Ehos.Environments.Cluster` is configured with, since both write EHOS objects as the same
  account.
  """

  @behaviour Ehos.Deployments.Cluster

  alias Ehos.Cluster.Client
  alias Ehos.Deployments.Cluster
  alias Ehos.Environments.Cluster, as: EnvironmentsCluster

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @field_manager "ehos-governance"

  @impl true
  def apply_application(name) do
    %{
      "apiVersion" => @api_version,
      "kind" => "EhosApplication",
      "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
      "spec" => %{"displayName" => name}
    }
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  @impl true
  def apply_deployment(%{"application" => application, "environment" => environment} = spec) do
    %{
      "apiVersion" => @api_version,
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => Cluster.name(application, environment),
        "namespace" => Ehos.Cluster.namespace(),
        # D-100: what an environment's namespace waits for, found by the environment's label, and
        # what names a schema, which the operator drops only when no other deployment does.
        "labels" => labels(spec),
        # #2477: what it wrote, which a definition that does not know a field keeps all the same.
        "annotations" => %{Cluster.written_annotation() => Cluster.written(spec)}
      },
      "spec" => spec
    }
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  defp labels(%{"application" => application, "environment" => environment} = spec) do
    labels = %{
      Ehos.Cluster.application_label() => application,
      Ehos.Cluster.environment_label() => environment
    }

    case spec do
      %{"data" => %{"schema" => schema, "resource" => resource}} ->
        labels
        |> Map.put(Ehos.Cluster.schema_label(), schema)
        |> Map.put(Ehos.Cluster.resource_label(), resource)

      _no_database ->
        labels
    end
  end

  @impl true
  def deployment_spec(name) do
    operation =
      K8s.Client.get(@api_version, "EhosDeployment",
        namespace: Ehos.Cluster.namespace(),
        name: name
      )

    with {:ok, object} <- read(operation),
         do: {:ok, object["spec"] || %{}}
  end

  @impl true
  def deployment_data_ready(name) do
    operation =
      K8s.Client.get(@api_version, "EhosDeployment",
        namespace: Ehos.Cluster.namespace(),
        name: name
      )

    with {:ok, object} <- read(operation) do
      conditions = object |> get_in(["status", "conditions"]) |> List.wrap()
      {:ok, Enum.find(conditions, &(is_map(&1) and &1["type"] == "DataReady"))}
    end
  end

  @impl true
  def deployment_objects do
    operation =
      K8s.Client.list(@api_version, "EhosDeployment", namespace: Ehos.Cluster.namespace())

    with {:ok, items} <- operation |> read() |> Ehos.Cluster.items() do
      {:ok, Map.new(items, &{get_in(&1, ["metadata", "name"]), &1})}
    end
  end

  @impl true
  def delete_deployment(name) do
    operation =
      K8s.Client.delete(@api_version, "EhosDeployment",
        namespace: Ehos.Cluster.namespace(),
        name: name
      )

    case run(operation) do
      :ok -> :ok
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp read(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      Client.current().read(conn, operation, Cluster.timeout())
    end
  end

  defp run(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      Client.current().run(conn, operation, Cluster.timeout())
    end
  end
end

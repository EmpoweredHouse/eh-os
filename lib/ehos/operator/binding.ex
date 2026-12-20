defmodule Ehos.Operator.Binding do
  @moduledoc """
  Builds the Kubernetes manifests the operator makes for a deployment's data binding (D-54, D-55).
  The governance plane resolved the binding, and wrote it as the `EhosDeployment`'s `spec.data`:
  the data resource, a CloudNativePG `Cluster` in `ehos-data`, and the schema.

  For application `ledger` in environment `production`, bound to `shared`:

    * in `ehos-data`, two `DatabaseRole`s, `ehos_ledger_production_owner` and
      `ehos_ledger_production_app`, each logging in with a connection limit and nothing more, kept
      when their object goes;
    * their passwords, each a `kubernetes.io/basic-auth` Secret `ehos-role-…` written once in
      `ehos-data`, which the role names and CloudNativePG reloads, and its copy in the
      environment's namespace, since a workload reads only its own namespace's Secrets, which also
      holds the role's connection as `uri`, the workload's `DATABASE_URL`;
    * in `ehos-data`, two group roles, `ehos_ledger_production_read` and
      `ehos_ledger_production_write`, which do not log in and have no password, kept when their
      objects go: a session's role is made a member of one (D-171);
    * the schema, an entry of the `Database` `shared-apps`, owned by the owner role;
    * in the environment's namespace, the rule that lets the application's pods reach the
      instance on 5432, and nothing else of `ehos-data`;
    * the grants Job, run as the owner role, which gives the runtime role and the two groups what
      CloudNativePG does not manage (`Ehos.Operator.Grants`).

  It also builds the object that disarms and drops `ehos_sessions`, the managing role an earlier
  design put on every instance (D-171), which `Ehos.Operator.SessionsRole` writes.

  Every object carries the managed-by label, which the admission policies recognise, and the
  environment's and application's labels.
  """

  alias Ehos.Cluster.Room
  alias Ehos.Operator.Environment

  @enforce_keys [:application, :environment, :resource, :schema]
  # D-100: whether its data is dropped with its deployment, as the spec asks.
  # D-143: the environment's type, which the operator reads from the EhosEnvironment, and the Jobs'
  # PriorityClass follows.
  # D-170: whether an earlier deployment of the binding had its data ready, as the governance plane
  # recorded it; on a database outside the installation, the provisioning Job then makes no schema.
  # #1737: the governance plane's decision the spec carries, so each deployment there runs its own
  # provisioning Job.
  # D-196: where the governance plane resolved the binding, which the operator acts at alone; nil
  # for a spec decided before it was recorded, which `Ehos.Operator.Place` reads as an instance's.
  defstruct @enforce_keys ++
              [
                reclaim: false,
                data_ready: false,
                environment_type: nil,
                decision: nil,
                location: nil
              ]

  @typedoc "A deployment's data binding."
  @type t :: %__MODULE__{
          application: String.t(),
          environment: String.t(),
          resource: String.t(),
          schema: String.t(),
          reclaim: boolean(),
          data_ready: boolean(),
          environment_type: :production | :ephemeral | nil,
          decision: String.t() | nil,
          location: place() | nil
        }

  @typedoc """
  Where the register says a binding's resource is (D-196): an instance's provider, or a database
  outside the installation's provider, host, port and database.
  """
  @type place ::
          %{provider: :cloudnativepg}
          | %{provider: :external, host: String.t(), port: 1..65_535, database: String.t()}

  @typedoc """
  The installation's settings (`Ehos.Operator.Environment`): the image the grants Job runs,
  EHOS's own, pinned by digest, and each role's connection limit.
  """
  @type settings :: Environment.t()

  @typedoc "One of a binding's two roles, which log in."
  @type role :: :owner | :app

  @typedoc "One of a binding's two group roles, which do not log in (D-171)."
  @type group :: :read | :write

  @data "ehos-data"
  @sessions "ehos_sessions"
  @sessions_dropped "ehos.empowered.house/sessions-role-dropped"
  @sessions_waits "ehos.empowered.house/sessions-role-waits"
  # D-149: a role in it may take the connections an instance keeps for its applications.
  @reserved "pg_use_reserved_connections"
  @application_label Ehos.Cluster.application_label()
  @environment_pattern ~r/\A[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?\z/
  @resource_pattern ~r/\A[a-z]([-a-z0-9]{0,48}[a-z0-9])?\z/
  @schema_pattern ~r/\A[a-z][a-z0-9_]{0,56}\z/

  # A finished grants Job is deleted, with its pod, after this long; the deployment's status
  # remembers that it succeeded (D-54).
  @job_ttl_seconds 3_600

  @doc "The namespace of the data resources (D-54)."
  @spec data_namespace() :: String.t()
  def data_namespace, do: @data

  @doc "The label naming the application a pod or an object belongs to."
  @spec application_label() :: String.t()
  def application_label, do: @application_label

  @doc """
  The binding an `EhosDeployment`, as the API server returned it, asks for: `{:ok, binding}`,
  `:none` when it needs no database, or `{:error, message}` when its names are not ones the
  operator writes into SQL, object names and API paths, or its schema is not the application's in
  the environment. The definition checks all of it too; the operator does not rely on that (D-55).
  """
  @spec from_deployment(map()) :: {:ok, t()} | :none | {:error, String.t()}
  def from_deployment(%{"spec" => %{"data" => data} = spec}) when is_map(data) do
    with %{"resource" => resource, "schema" => schema} <- data,
         %{"application" => application, "environment" => environment} <- spec,
         true <- Ehos.Cluster.application_name?(application),
         true <- matches?(environment, @environment_pattern),
         true <- matches?(resource, @resource_pattern),
         true <- matches?(schema, @schema_pattern),
         # D-63: the governance plane derives the name; this only checks it is the pair's.
         true <- schema == schema_name(application, environment),
         {:ok, place} <- place(data["location"]) do
      {:ok,
       %__MODULE__{
         application: application,
         environment: environment,
         resource: resource,
         schema: schema,
         reclaim: data["reclaim"] == "delete",
         data_ready: data["ready"] == true,
         decision: decision(spec["deployment"]),
         location: place
       }}
    else
      _invalid ->
        {:error,
         "The deployment's data binding names no valid resource or place, or a schema that " <>
           "is not ehos_<application>_<environment>."}
    end
  end

  def from_deployment(_deployment), do: :none

  defp place(nil), do: {:ok, nil}

  defp place(%{"provider" => "cloudnativepg"} = place) when map_size(place) == 1,
    do: {:ok, %{provider: :cloudnativepg}}

  defp place(%{"provider" => "external", "host" => host, "port" => port, "database" => db})
       when is_binary(host) and host != "" and is_integer(port) and port in 1..65_535 and
              is_binary(db) and db != "",
       do: {:ok, %{provider: :external, host: host, port: port, database: db}}

  defp place(_invalid), do: :invalid

  defp decision(decision) when is_binary(decision), do: decision
  defp decision(_none), do: nil

  defp matches?(value, pattern), do: is_binary(value) and value =~ pattern

  @doc """
  The schema of `application` in `environment` (D-63), each `-` written as `_`, which the
  governance plane derives: `a` in `b-c` and `a-b` in `c` name one.

      iex> Ehos.Operator.Binding.schema_name("ledger", "stand-in")
      "ehos_ledger_stand_in"
  """
  @spec schema_name(String.t(), String.t()) :: String.t()
  def schema_name(application, environment),
    do: String.replace("ehos_#{application}_#{environment}", "-", "_")

  @doc "Whether `schema` is a name the operator writes into SQL, object names and API paths."
  @spec schema?(term()) :: boolean()
  def schema?(schema), do: matches?(schema, @schema_pattern)

  @doc """
  A role's name in PostgreSQL.

      iex> Ehos.Operator.Binding.role_name(%Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}, :owner)
      "ehos_ledger_production_owner"
  """
  @spec role_name(t(), role() | group()) :: String.t()
  def role_name(%__MODULE__{schema: schema}, role), do: "#{schema}_#{role}"

  @doc "A binding's two group roles (D-171)."
  @spec groups() :: [group()]
  def groups, do: [:read, :write]

  @doc "The name of a role's or a group's `DatabaseRole` object in `ehos-data`."
  @spec role_object_name(t(), role() | group()) :: String.t()
  def role_object_name(binding, role), do: dashed(role_name(binding, role))

  @doc """
  The name of a role's password Secret: its copy's in the environment, and its own in `ehos-data`
  on an instance, where its `DatabaseRole` names it (`data_secret_name/3`).
  """
  @spec secret_name(t(), role()) :: String.t()
  def secret_name(binding, role), do: "ehos-role-" <> dashed(role_name(binding, role))

  @doc """
  The name of a role's password Secret in `ehos-data`: on an instance, the copy's
  (`secret_name/2`); on a database outside the installation, `outside_secret_name/2`'s. `a` in
  `b-c` and `a-b` in `c` name one schema, and the operator may not read a Secret there to see
  whose it is.

      iex> binding = %Ehos.Operator.Binding{application: "a", environment: "b-c", resource: "billing", schema: "ehos_a_b_c"}
      iex> Ehos.Operator.Binding.data_secret_name(binding, :owner, %{external_resources: %{"billing" => %{}}})
      "ehos-role-billing.a.b-c-owner"
      iex> Ehos.Operator.Binding.data_secret_name(binding, :owner, %{external_resources: %{}})
      "ehos-role-ehos-a-b-c-owner"
  """
  @spec data_secret_name(t(), role(), located()) :: String.t()
  def data_secret_name(binding, role, %{external_resources: external}) do
    if Map.has_key?(external, binding.resource),
      do: outside_secret_name(binding, role),
      else: secret_name(binding, role)
  end

  @doc """
  The name of a role's password Secret in `ehos-data` on a database outside the installation,
  which the provisioning Job reads: the resource's, the application's and the environment's names
  apart (D-198, D-202). None of them holds a `.`, so only a binding of the same names on the same
  resource shares it, never one on another resource or of other names whose schema has the same
  name.

      iex> Ehos.Operator.Binding.outside_secret_name(%Ehos.Operator.Binding{application: "a-b", environment: "c", resource: "billing", schema: "ehos_a_b_c"}, :app)
      "ehos-role-billing.a-b.c-app"
  """
  @spec outside_secret_name(t(), role()) :: String.t()
  def outside_secret_name(binding, role),
    do: "ehos-role-#{binding.resource}.#{binding.application}.#{binding.environment}-#{role}"

  @doc "The name of the rule that lets the application's pods reach the instance."
  @spec network_policy_name(t()) :: String.t()
  def network_policy_name(binding), do: "ehos-data-" <> binding.application

  @doc "The environment's namespace (D-55)."
  @spec namespace(t()) :: String.t()
  def namespace(%__MODULE__{environment: environment}),
    do: Environment.namespace_name(environment)

  @doc """
  A role's password Secret in `namespace`: in `ehos-data`, where the `DatabaseRole` names it and
  CloudNativePG reloads it, or the provisioning Job reads it (D-170), named by
  `data_secret_name/3`; or its copy in the environment's namespace, which also holds the role's
  connection as `uri` (`uri/4`).
  """
  @spec password(t(), role(), String.t(), String.t(), located()) :: map()
  def password(binding, role, password, namespace, settings) do
    {name, labels, data} =
      if namespace == @data,
        do:
          {data_secret_name(binding, role, settings),
           Map.put(labels(binding), "cnpg.io/reload", "true"), %{}},
        else:
          {secret_name(binding, role), labels(binding),
           %{"uri" => uri(binding, role, password, settings)}}

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{
        "name" => name,
        "namespace" => namespace,
        "labels" => labels
      },
      "stringData" =>
        Map.merge(data, %{"username" => role_name(binding, role), "password" => password})
    }
  end

  @typedoc """
  What says where a binding's database is: the installation's settings, or any map with their
  `external_resources` (D-170).
  """
  @type located :: %{required(:external_resources) => map(), optional(atom()) => term()}

  @typedoc """
  Where a binding's database is (D-170): its host, port and database, the `ConfigMap` that holds
  the CA a client verifies the server against, the address ranges it answers from, or nil for
  an instance in `ehos-data`, which an environment reaches as pods, and how a login there is bound
  to TLS (D-240).
  """
  @type location :: %{
          host: String.t(),
          port: 1..65_535,
          database: String.t(),
          ca: String.t(),
          ranges: [String.t()] | nil,
          channel_binding: Ehos.ChannelBinding.t()
        }

  @doc """
  Where `binding`'s database is: the instance's read-write Service in `ehos-data`, its `apps`
  database and the data CA, with channel binding required, or, for a resource the chart lists as a
  database outside the installation, the entry's host, port and database, its own CA's copy
  `ehos-data-ca-<resource>`, its address ranges (D-170) and its channel binding (D-240). Only the
  chart's settings say which, never the deployment's spec.

      iex> binding = %Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}
      iex> Ehos.Operator.Binding.location(binding, %{external_resources: %{}})
      %{host: "shared-rw.ehos-data.svc", port: 5432, database: "apps", ca: "ehos-data-ca", ranges: nil, channel_binding: :require}
  """
  @spec location(t(), located()) :: location()
  def location(%__MODULE__{resource: resource}, %{external_resources: external}) do
    case Map.fetch(external, resource) do
      {:ok, entry} ->
        %{
          host: entry.host,
          port: entry.port,
          database: entry.database,
          ca: "ehos-data-ca-" <> resource,
          ranges: entry.address_ranges,
          channel_binding: entry.channel_binding
        }

      :error ->
        %{
          host: "#{resource}-rw.#{@data}.svc",
          port: 5432,
          database: "apps",
          ca: "ehos-data-ca",
          ranges: nil,
          # D-240: an instance EHOS runs offers SCRAM-SHA-256-PLUS; nothing in the chart lowers it.
          channel_binding: :require
        }
    end
  end

  @doc """
  A role's connection to its database, the workload's `DATABASE_URL` (D-56): where the database is
  (`location/2`), and the role's name and password, each percent-encoded but for the characters a
  URL leaves as they are, so a password with `/`, `#` or `@` stays the password. A generated
  password needs no escaping, nor does a database's name the chart takes. It names no TLS setting:
  the workload verifies the server against `DATABASE_CA_CERT_FILE`.

      iex> binding = %Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}
      iex> Ehos.Operator.Binding.uri(binding, :app, "secret", %{external_resources: %{}})
      "postgresql://ehos_ledger_production_app:secret@shared-rw.ehos-data.svc:5432/apps"
  """
  @spec uri(t(), role(), String.t(), located()) :: String.t()
  def uri(binding, role, password, settings) do
    %{host: host, port: port, database: database} = location(binding, settings)
    user = binding |> role_name(role) |> userinfo()
    "postgresql://#{user}:#{userinfo(password)}@#{host}:#{port}/#{database}"
  end

  defp userinfo(part), do: URI.encode(part, &URI.char_unreserved?/1)

  @doc "A new password: 32 random bytes, URL-safe."
  @spec new_password() :: String.t()
  def new_password, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc """
  A role, as a `DatabaseRole` in `ehos-data`: it logs in, within its connection limit, may take the
  connections the instance keeps for its applications (D-149), and has no other attribute,
  membership or client certificate, as the admission policy requires (D-55).
  """
  @spec database_role(t(), role(), settings()) :: map()
  def database_role(binding, role, settings) do
    limit =
      case role do
        :owner -> settings.owner_connection_limit
        :app -> settings.runtime_connection_limit
      end

    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => role_object_name(binding, role),
        # D-100: a role made to be dropped with its deployment says so from the start, which the
        # admission policy holds unchanged, so only such a role may ever be made dropped.
        "namespace" => @data,
        "labels" => role_labels(binding)
      },
      "spec" => %{
        "cluster" => %{"name" => binding.resource},
        "name" => role_name(binding, role),
        "comment" => comment(binding, role),
        "login" => true,
        "connectionLimit" => limit,
        # D-149: a session's role never takes the connections kept for the applications.
        "inRoles" => [@reserved],
        "databaseRoleReclaimPolicy" => "retain",
        "passwordSecret" => %{"name" => secret_name(binding, role)}
      }
    }
  end

  @doc """
  A group role of the binding's schema (D-171), as a `DatabaseRole` in `ehos-data`: it does not
  log in, has no password (`disablePassword`), no client certificate, no membership and no other
  attribute, and is kept when its object goes, as the binding's roles are: one made for an
  ephemeral environment carries the reclaim label from the start, and is dropped with them. The
  grants Job gives it its privileges in the schema; the admission policy admits a group only so.
  """
  @spec group_role(t(), group()) :: map()
  def group_role(binding, group) when group in [:read, :write] do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => role_object_name(binding, group),
        "namespace" => @data,
        "labels" => role_labels(binding)
      },
      "spec" => %{
        "cluster" => %{"name" => binding.resource},
        "name" => role_name(binding, group),
        "comment" => comment(binding, group),
        "login" => false,
        "inRoles" => [],
        "disablePassword" => true,
        "databaseRoleReclaimPolicy" => "retain"
      }
    }
  end

  @doc """
  The comment on a role or a group of the binding, which says whose it is: CloudNativePG writes it
  from the `DatabaseRole`, and on a database outside the installation the provisioning Job writes
  it and reads it back as the binding's claim (D-170).

      iex> binding = %Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}
      iex> Ehos.Operator.Binding.comment(binding, :owner)
      "EHOS: ledger in production, owner: migrates its schema"
  """
  @spec comment(t(), role() | group()) :: String.t()
  def comment(binding, role) do
    purpose = if role in [:read, :write], do: group_purpose(role), else: role_purpose(role)
    "EHOS: #{binding.application} in #{binding.environment}, #{purpose}"
  end

  defp group_purpose(:read), do: "group: reads its tables, for a session's role"
  defp group_purpose(:write), do: "group: reads and writes its rows, for a session's role"

  @doc """
  The managing role's name in PostgreSQL, the same on every instance: an earlier design's (D-116),
  which D-171 disarms and drops.
  """
  @spec sessions_role_name() :: String.t()
  def sessions_role_name, do: @sessions

  @doc "The name of `resource`'s managing role's `DatabaseRole` object in `ehos-data`."
  @spec sessions_object_name(String.t()) :: String.t()
  def sessions_object_name(resource), do: resource <> "-ehos-sessions"

  @doc """
  The annotation on an instance's `apps` `Database` once its managing role is dropped, or found
  never made, whose value is the uid of the instance's `Cluster` (D-171): a `Cluster` made again,
  or restored from a backup, has another uid, and is disarmed again.
  """
  @spec sessions_dropped_mark() :: String.t()
  def sessions_dropped_mark, do: @sessions_dropped

  @doc """
  The annotation on an instance's `apps` `Database` that says what the drop of its managing role
  waits for, while it waits (D-171).
  """
  @spec sessions_waits_mark() :: String.t()
  def sessions_waits_mark, do: @sessions_waits

  @doc """
  The name of `resource`'s managing role's password Secret in `ehos-data`, which a version from
  0.24.0 to 0.28.0 wrote, and which the installation administrator deletes (D-171).
  """
  @spec sessions_secret_name(String.t()) :: String.t()
  def sessions_secret_name(resource), do: "ehos-sessions-" <> resource

  @doc """
  The managing role on `resource`, disarmed (D-171), as a `DatabaseRole` in `ehos-data`: it does
  not log in, makes no role, is a member of no role, has no password (`disablePassword`) and no
  connection, and is dropped when its object goes. CloudNativePG applies it to the role a version
  from 0.24.0 to 0.28.0 made, revoking its memberships, and makes it so where there was none. The
  admission policy admits the role in this shape alone.
  """
  @spec sessions_role_disarmed(String.t()) :: map()
  def sessions_role_disarmed(resource) do
    {managed_by, operator} = Environment.managed_by()

    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => sessions_object_name(resource),
        "namespace" => @data,
        "labels" => %{managed_by => operator, "ehos.empowered.house/resource" => resource}
      },
      "spec" => %{
        "cluster" => %{"name" => resource},
        "name" => @sessions,
        "comment" =>
          "EHOS: an earlier design's managing role, disarmed, and dropped with this object",
        "login" => false,
        "createrole" => false,
        "inRoles" => [],
        "connectionLimit" => 0,
        "disablePassword" => true,
        "databaseRoleReclaimPolicy" => "delete"
      }
    }
  end

  defp role_purpose(:owner), do: "owner: migrates its schema"
  defp role_purpose(:app), do: "runtime: reads and writes its tables"

  @doc "The name of the `Database` that manages `resource`'s `apps`."
  @spec database_name(String.t()) :: String.t()
  def database_name(resource), do: resource <> "-apps"

  @doc "The binding's entry among `apps`'s schemas: its name and its owner."
  @spec schema_entry(t()) :: map()
  def schema_entry(binding),
    do: %{"name" => binding.schema, "owner" => role_name(binding, :owner)}

  @doc """
  The `Database` that manages `resource`'s `apps`, with `schemas`: owned by `apps_owner`, as the
  bootstrap made it, and kept when its object goes (D-54).
  """
  @spec database(String.t(), [map()]) :: map()
  def database(resource, schemas) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Database",
      "metadata" => %{
        "name" => database_name(resource),
        "namespace" => @data,
        "labels" => %{"app.kubernetes.io/managed-by" => "ehos-operator"}
      },
      "spec" => %{
        "cluster" => %{"name" => resource},
        "name" => "apps",
        "owner" => "apps_owner",
        "ensure" => "present",
        "databaseReclaimPolicy" => "retain",
        "schemas" => schemas
      }
    }
  end

  @doc """
  The rule that lets the application's pods reach its data resource (D-55): an instance's pods on
  5432, and nothing else of `ehos-data`, or a database outside the installation's address ranges
  on its port alone (D-170), each range as the chart lists it, which admission compares it with.
  An environment denies all egress otherwise.
  """
  @spec network_policy(t(), located()) :: map()
  def network_policy(binding, settings) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{
        "name" => network_policy_name(binding),
        "namespace" => namespace(binding),
        "labels" => labels(binding)
      },
      "spec" => %{
        "podSelector" => %{"matchLabels" => %{@application_label => binding.application}},
        "policyTypes" => ["Egress"],
        "egress" => [egress(binding, location(binding, settings))]
      }
    }
  end

  defp egress(binding, %{ranges: nil}) do
    %{
      "to" => [
        %{
          "namespaceSelector" => %{
            "matchLabels" => %{"kubernetes.io/metadata.name" => @data}
          },
          "podSelector" => %{
            "matchLabels" => %{
              "cnpg.io/cluster" => binding.resource,
              "cnpg.io/podRole" => "instance"
            }
          }
        }
      ],
      "ports" => [%{"port" => 5432, "protocol" => "TCP"}]
    }
  end

  defp egress(_binding, %{ranges: ranges, port: port}) do
    %{
      "to" => Enum.map(ranges, &%{"ipBlock" => %{"cidr" => &1}}),
      "ports" => [%{"port" => port, "protocol" => "TCP"}]
    }
  end

  @doc """
  The grants Job's name: the application's, and a digest of what it grants with, the uid of the
  instance's `Cluster` and whether it pulls with a credential, so a changed binding, image or
  credential runs it again, and so does an instance made again under its name, which has no
  grants; an unchanged one does not. For a database outside the installation, `instance_uid` is
  the name of the provisioning Job that made the roles, which changes with where the database is
  and with the roles' passwords (`Ehos.Operator.ProvisionJob.name/5`).
  """
  @spec job_name(t(), settings(), String.t()) :: String.t()
  def job_name(binding, settings, instance_uid) when is_binary(instance_uid) do
    digest =
      :crypto.hash(
        :sha256,
        Enum.join(
          [
            binding.application,
            binding.resource,
            binding.schema,
            instance_uid,
            settings.image,
            to_string(settings.pull_credential != nil)
          ],
          "\n"
        )
      )
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

    # A Job's name is at most 63 characters: 12 for the prefix, 40 for the application, 11 for
    # the digest, which covers the whole name.
    "ehos-grants-#{String.slice(binding.application, 0, 40)}-#{digest}"
  end

  @doc """
  The grants Job (D-54): EHOS's own image, run as the owner role, which may grant on its own
  schema, so it needs no superuser. It verifies the server's certificate against the data CA's
  copy (D-59), or the copy of a database outside the installation's own CA (D-170), and reaches
  the database under the application's network rule (`location/2`). When the
  installation has a pull credential, its pod names the environment's copy, as a workload's pod
  does (D-55): EHOS's image is as private as an application's. `instance_uid` is the uid of the
  instance's `Cluster`, which its name carries (`job_name/3`).
  """
  @spec grants_job(t(), settings(), String.t()) :: map()
  def grants_job(binding, settings, instance_uid) do
    labels = Map.put(labels(binding), @application_label, binding.application)
    owner = role_name(binding, :owner)

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => job_name(binding, settings, instance_uid),
        "namespace" => namespace(binding),
        "labels" => labels
      },
      "spec" => %{
        "backoffLimit" => 6,
        "activeDeadlineSeconds" => 600,
        "ttlSecondsAfterFinished" => @job_ttl_seconds,
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => owner_pod(binding, settings, owner, "grants", "Ehos.Operator.Grants.run()")
        }
      }
    }
  end

  @doc """
  The reclaim Job's name (D-100): one per binding, which goes with the deployment that made it.
  """
  @spec reclaim_job_name(t()) :: String.t()
  def reclaim_job_name(binding) do
    digest =
      :crypto.hash(
        :sha256,
        Enum.join([binding.application, binding.resource, binding.schema], "\n")
      )
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

    "ehos-reclaim-#{String.slice(binding.application, 0, 39)}-#{digest}"
  end

  @doc """
  The reclaim Job (D-100): EHOS's own image, run as the owner role, which drops its own schema with
  everything in it (`Ehos.Operator.Reclaim`), as the grants Job runs and reaches the instance.
  """
  @spec reclaim_job(t(), settings()) :: map()
  def reclaim_job(binding, settings) do
    labels = Map.put(labels(binding), @application_label, binding.application)
    owner = role_name(binding, :owner)

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => reclaim_job_name(binding),
        "namespace" => namespace(binding),
        "labels" => labels
      },
      "spec" => %{
        "backoffLimit" => 6,
        "activeDeadlineSeconds" => 600,
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => owner_pod(binding, settings, owner, "reclaim", "Ehos.Operator.Reclaim.run()")
        }
      }
    }
  end

  # A pod of EHOS's own image that runs `call` as the schema's owner role.
  defp owner_pod(binding, settings, owner, container, call) do
    location = location(binding, settings)

    pod = %{
      "restartPolicy" => "Never",
      "automountServiceAccountToken" => false,
      # D-243: no variable for each Service in the namespace.
      "enableServiceLinks" => false,
      "securityContext" => %{
        "runAsNonRoot" => true,
        "runAsUser" => 65_534,
        "runAsGroup" => 65_534,
        "seccompProfile" => %{"type" => "RuntimeDefault"}
      },
      "containers" => [
        %{
          "name" => container,
          "image" => settings.image,
          "command" => ["/app/bin/ehos", "eval", call],
          "env" => [
            # Any role but governance: the release reads no database settings then.
            %{"name" => "EHOS_ROLE", "value" => "operator"},
            %{"name" => "PGHOST", "value" => location.host},
            %{"name" => "PGPORT", "value" => Integer.to_string(location.port)},
            %{"name" => "PGDATABASE", "value" => location.database},
            %{"name" => "PGUSER", "value" => owner},
            %{
              "name" => "PGPASSWORD",
              "valueFrom" => %{
                "secretKeyRef" => %{
                  "name" => secret_name(binding, :owner),
                  "key" => "password"
                }
              }
            },
            %{"name" => "PGSSLROOTCERT", "value" => "/etc/ehos/data-ca/ca.crt"},
            %{
              "name" => "PGCHANNELBINDING",
              "value" => Ehos.ChannelBinding.to_variable(location.channel_binding)
            },
            %{"name" => "EHOS_SCHEMA", "value" => binding.schema},
            %{"name" => "EHOS_RUNTIME_ROLE", "value" => role_name(binding, :app)}
          ],
          # D-143: the grants Job's, as the governance plane counts it beside a rollout; the reclaim
          # Job runs as an environment is taken down, when no rollout needs the room.
          "resources" => Room.grants_job(),
          "securityContext" => %{
            "allowPrivilegeEscalation" => false,
            "readOnlyRootFilesystem" => true,
            "capabilities" => %{"drop" => ["ALL"]}
          },
          "volumeMounts" => [
            %{"name" => "data-ca", "mountPath" => "/etc/ehos/data-ca", "readOnly" => true},
            %{"name" => "tmp", "mountPath" => "/tmp"}
          ]
        }
      ],
      "volumes" => [
        %{"name" => "data-ca", "configMap" => %{"name" => location.ca}},
        Environment.tmp_volume(settings)
      ]
    }

    pod
    |> Map.merge(Environment.image_pull_secrets(settings))
    |> Map.merge(Environment.priority(settings, binding.environment_type))
  end

  @doc "The label a role carries when it is made to be dropped with its deployment (D-100)."
  @spec reclaim_label() :: {String.t(), String.t()}
  def reclaim_label, do: {"ehos.empowered.house/reclaim", "delete"}

  defp role_labels(%__MODULE__{reclaim: true} = binding) do
    {key, value} = reclaim_label()
    Map.put(labels(binding), key, value)
  end

  defp role_labels(binding), do: labels(binding)

  @doc """
  The labels every object made for an application in an environment carries, for its binding or
  its workload, by which they are found again.
  """
  @spec labels(%{
          required(:application) => String.t(),
          required(:environment) => String.t(),
          optional(atom()) => term()
        }) :: %{String.t() => String.t()}
  def labels(binding) do
    {managed_by, operator} = Environment.managed_by()

    %{
      managed_by => operator,
      Environment.environment_label() => binding.environment,
      @application_label => binding.application
    }
  end

  defp dashed(name), do: String.replace(name, "_", "-")
end

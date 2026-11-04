defmodule Ehos.Operator.Binding do
  @moduledoc """
  What the operator makes for a deployment's data binding (D-54, D-55, D-59), as Kubernetes
  manifests. The governance plane resolved the binding, and wrote it as the `EhosDeployment`'s
  `spec.data`: the data resource, a CloudNativePG `Cluster` in `ehos-data`, and the schema.

  For application `ledger` in environment `production`, bound to `shared`:

    * in `ehos-data`, two `DatabaseRole`s, `ehos_ledger_production_owner` and
      `ehos_ledger_production_app`, each logging in with a connection limit and nothing more, kept
      when their object goes;
    * their passwords, each a `kubernetes.io/basic-auth` Secret `ehos-role-…` written once in
      `ehos-data`, which the role names and CloudNativePG reloads, and its copy in the
      environment's namespace, since a workload reads only its own namespace's Secrets, which also
      holds the role's connection as `uri`, the workload's `DATABASE_URL` (D-56);
    * the schema, an entry of the `Database` `shared-apps`, owned by the owner role;
    * in the environment's namespace, the rule that lets the application's pods reach the
      instance on 5432, and nothing else of `ehos-data`;
    * the grants Job, run as the owner role, which gives the runtime role what CloudNativePG does
      not manage (`Ehos.Operator.Grants`);
    * on the instance, once for every binding there, the managing role `ehos_sessions` and its
      password, which OpenBao makes and drops a person's session's role with (D-116).

  Every object carries the managed-by label, which the admission policies recognise, and the
  environment's and application's labels.
  """

  alias Ehos.Cluster.Room
  alias Ehos.Operator.Environment

  @enforce_keys [:application, :environment, :resource, :schema]
  # D-100: whether its data is dropped with its deployment, as the spec asks.
  # D-143: the environment's type, which the operator reads from the EhosEnvironment, and the Jobs'
  # PriorityClass follows.
  defstruct @enforce_keys ++ [reclaim: false, environment_type: nil]

  @typedoc "A deployment's data binding."
  @type t :: %__MODULE__{
          application: String.t(),
          environment: String.t(),
          resource: String.t(),
          schema: String.t(),
          reclaim: boolean(),
          environment_type: :production | :ephemeral | nil
        }

  @typedoc """
  The installation's settings (`Ehos.Operator.Environment`): the image the grants Job runs,
  EHOS's own, pinned by digest, and each role's connection limit.
  """
  @type settings :: Environment.t()

  @typedoc "One of a binding's two roles."
  @type role :: :owner | :app

  @data "ehos-data"
  @sessions "ehos_sessions"
  # D-149: a role in it may take the connections an instance keeps for its applications.
  @reserved "pg_use_reserved_connections"
  # D-116: a session's role holds at most 3 connections, and OpenBao's connection 2 of these.
  @sessions_connection_limit 3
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
         true <- schema == String.replace("ehos_#{application}_#{environment}", "-", "_") do
      {:ok,
       %__MODULE__{
         application: application,
         environment: environment,
         resource: resource,
         schema: schema,
         reclaim: data["reclaim"] == "delete"
       }}
    else
      _invalid ->
        {:error,
         "The deployment's data binding names no valid resource, or a schema that is not " <>
           "ehos_<application>_<environment>."}
    end
  end

  def from_deployment(_deployment), do: :none

  defp matches?(value, pattern), do: is_binary(value) and value =~ pattern

  @doc """
  A role's name in PostgreSQL.

      iex> Ehos.Operator.Binding.role_name(%Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}, :owner)
      "ehos_ledger_production_owner"
  """
  @spec role_name(t(), role()) :: String.t()
  def role_name(%__MODULE__{schema: schema}, role), do: "#{schema}_#{role}"

  @doc "The name of a role's `DatabaseRole` object in `ehos-data`."
  @spec role_object_name(t(), role()) :: String.t()
  def role_object_name(binding, role), do: dashed(role_name(binding, role))

  @doc "The name of a role's password Secret, the same in `ehos-data` and in the environment."
  @spec secret_name(t(), role()) :: String.t()
  def secret_name(binding, role), do: "ehos-role-" <> dashed(role_name(binding, role))

  @doc "The name of the rule that lets the application's pods reach the instance."
  @spec network_policy_name(t()) :: String.t()
  def network_policy_name(binding), do: "ehos-data-" <> binding.application

  @doc "The environment's namespace (D-55)."
  @spec namespace(t()) :: String.t()
  def namespace(%__MODULE__{environment: environment}),
    do: Environment.namespace_name(environment)

  @doc """
  A role's password Secret in `namespace`: in `ehos-data`, where the `DatabaseRole` names it and
  CloudNativePG reloads it, or its copy in the environment's namespace, which also holds the
  role's connection as `uri` (`uri/3`).
  """
  @spec password(t(), role(), String.t(), String.t()) :: map()
  def password(binding, role, password, namespace) do
    {labels, data} =
      if namespace == @data,
        do: {Map.put(labels(binding), "cnpg.io/reload", "true"), %{}},
        else: {labels(binding), %{"uri" => uri(binding, role, password)}}

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{
        "name" => secret_name(binding, role),
        "namespace" => namespace,
        "labels" => labels
      },
      "stringData" =>
        Map.merge(data, %{"username" => role_name(binding, role), "password" => password})
    }
  end

  @doc """
  A role's connection to its database, the workload's `DATABASE_URL` (D-56): the instance's
  read-write Service, `apps`, and the role's name and password, which need no escaping. It names no
  TLS setting: the workload verifies the server against `DATABASE_CA_CERT_FILE`.

      iex> binding = %Ehos.Operator.Binding{application: "ledger", environment: "production", resource: "shared", schema: "ehos_ledger_production"}
      iex> Ehos.Operator.Binding.uri(binding, :app, "secret")
      "postgresql://ehos_ledger_production_app:secret@shared-rw.ehos-data.svc:5432/apps"
  """
  @spec uri(t(), role(), String.t()) :: String.t()
  def uri(binding, role, password),
    do:
      "postgresql://#{role_name(binding, role)}:#{password}@#{binding.resource}-rw.#{@data}.svc:5432/apps"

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
        "comment" =>
          "EHOS: #{binding.application} in #{binding.environment}, #{role_purpose(role)}",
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
  The managing role's name in PostgreSQL, the same on every instance (D-116): OpenBao connects as
  it to make, renew and drop a person's session's role.
  """
  @spec sessions_role_name() :: String.t()
  def sessions_role_name, do: @sessions

  @doc "The name of `resource`'s managing role's `DatabaseRole` object in `ehos-data`."
  @spec sessions_object_name(String.t()) :: String.t()
  def sessions_object_name(resource), do: resource <> "-ehos-sessions"

  @doc """
  The annotation on an instance's `apps` `Database` once its managing role is made and its object
  let go (D-150), whose value is the uid of the instance's `Cluster` it was made on: CloudNativePG
  would otherwise revoke the memberships the role gets in the roles it makes.
  """
  @spec sessions_mark() :: String.t()
  def sessions_mark, do: "ehos.empowered.house/sessions-role"

  @doc "The name of `resource`'s managing role's password Secret in `ehos-data`."
  @spec sessions_secret_name(String.t()) :: String.t()
  def sessions_secret_name(resource), do: "ehos-sessions-" <> resource

  @doc """
  The managing role's password Secret in `ehos-data`, which its `DatabaseRole` names and
  CloudNativePG reloads. It is written once, and has no copy: only OpenBao is given the password
  (D-116).
  """
  @spec sessions_password(String.t(), String.t()) :: map()
  def sessions_password(resource, password) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{
        "name" => sessions_secret_name(resource),
        "namespace" => @data,
        "labels" => Map.put(sessions_labels(resource), "cnpg.io/reload", "true")
      },
      "stringData" => %{"username" => @sessions, "password" => password}
    }
  end

  @doc """
  The managing role on `resource` (D-116), as a `DatabaseRole` in `ehos-data`: it logs in, makes
  roles, may end any connection but a superuser's (`pg_signal_backend`, the applications' too) and
  may take the connections kept for the applications (D-149), within a connection limit of 3, and
  has nothing more, as the admission policy requires. It is kept when its object goes, which the
  operator deletes once CloudNativePG has made it (D-150).
  """
  @spec sessions_role(String.t()) :: map()
  def sessions_role(resource) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => sessions_object_name(resource),
        "namespace" => @data,
        "labels" => sessions_labels(resource)
      },
      "spec" => %{
        "cluster" => %{"name" => resource},
        "name" => @sessions,
        "comment" => "EHOS: makes and drops people's database sessions' roles, through OpenBao",
        "login" => true,
        "createrole" => true,
        "inRoles" => ["pg_signal_backend", @reserved],
        "connectionLimit" => @sessions_connection_limit,
        "databaseRoleReclaimPolicy" => "retain",
        "passwordSecret" => %{"name" => sessions_secret_name(resource)}
      }
    }
  end

  defp sessions_labels(resource) do
    {managed_by, operator} = Environment.managed_by()
    %{managed_by => operator, "ehos.empowered.house/resource" => resource}
  end

  @doc """
  Where the data CA's certificate is in OpenBao's pod, as the chart mounts it: OpenBao's
  PostgreSQL plugin reads `sslrootcert` as a path of its own.
  """
  @spec sessions_ca_file() :: String.t()
  def sessions_ca_file, do: "/openbao/data-ca/ca.crt"

  @doc """
  OpenBao's connection to `resource` as its managing role (D-116), with `password`: to the
  instance's read-write service, verified against the data CA (`verify-full`), at most two
  connections and one kept idle, below the role's limit of 3; passwords sent as SCRAM verifiers, so
  a failed statement in the instance's log shows none; a session's role named `ehos_s_` and a
  random suffix; and only a binding's two kinds of role allowed on it.
  """
  @spec sessions_connection(String.t(), String.t()) :: map()
  def sessions_connection(resource, password) when is_binary(password) do
    %{
      "plugin_name" => "postgresql-database-plugin",
      "connection_url" =>
        Enum.join(
          [
            "host=#{resource}-rw.#{@data}.svc",
            "port=5432",
            "dbname=apps",
            "user={{username}}",
            "password={{password}}",
            "sslmode=verify-full",
            "sslrootcert=#{sessions_ca_file()}",
            "connect_timeout=5"
          ],
          " "
        ),
      "username" => @sessions,
      "password" => password,
      "verify_connection" => true,
      "max_open_connections" => 2,
      "max_idle_connections" => 1,
      "password_authentication" => "scram-sha-256",
      "username_template" => "ehos_s_{{random 20 | lowercase}}",
      "allowed_roles" => ["ehos_*_read", "ehos_*_write"]
    }
  end

  @typedoc "What a session may do on its schema (D-116)."
  @type level :: :read | :write

  @doc "The OpenBao role a credential at `level` on the binding's schema is issued on."
  @spec session_role_name(t(), level()) :: String.t()
  def session_role_name(%__MODULE__{schema: schema}, level) when level in [:read, :write],
    do: "#{schema}_#{level}"

  @doc """
  The OpenBao role a session's credential at `level` is issued on (D-116), run on the instance as
  its managing role. Its statements:

    * make the role: it logs in until the lease ends (`VALID UNTIL`), with a connection limit of 3;
      the managing role is made a member that inherits and cannot set it, so it can drop what the
      role owns later; the schema is its search path; its defaults, which a session may change,
      cut a statement at 5 minutes, a lock wait at 5 seconds and an idle transaction at 1 minute;
      it reads the schema's tables and sequences, and at `:write` also inserts, updates and deletes
      rows and uses the sequences;
    * renew it: its `VALID UNTIL` moves to the lease's new end;
    * end it, if the role is still there: no more logins, each of its connections ended and waited
      for, what it owns dropped (a large object) with every privilege it was granted, and then the
      role. One block, which names no schema, so it still works after a teardown has dropped it,
      and does nothing for a role already gone, as after a restore of the instance: OpenBao runs a
      role's revocation in one transaction, and a statement that fails would keep the lease, and a
      removal waiting for it, for good.

  Its lifetime is an hour unless asked otherwise, `max_ttl` seconds at most. The schema's name is
  `[a-z0-9_]` (D-63), quoted.
  """
  @spec session_role(t(), level(), pos_integer()) :: map()
  def session_role(%__MODULE__{schema: schema} = binding, level, max_ttl)
      when level in [:read, :write] and is_integer(max_ttl) and max_ttl > 0 do
    %{
      "db_name" => binding.resource,
      "default_ttl" => min(3_600, max_ttl),
      "max_ttl" => max_ttl,
      "creation_statements" =>
        [
          ~s|CREATE ROLE "{{name}}" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}' CONNECTION LIMIT #{@sessions_connection_limit}|,
          ~s|GRANT "{{name}}" TO #{@sessions} WITH INHERIT TRUE, SET FALSE|,
          ~s|ALTER ROLE "{{name}}" SET search_path = "#{schema}"|,
          ~s|ALTER ROLE "{{name}}" SET statement_timeout = '5min'|,
          ~s|ALTER ROLE "{{name}}" SET lock_timeout = '5s'|,
          ~s|ALTER ROLE "{{name}}" SET idle_in_transaction_session_timeout = '1min'|,
          ~s|GRANT USAGE ON SCHEMA "#{schema}" TO "{{name}}"|,
          ~s|GRANT SELECT ON ALL TABLES IN SCHEMA "#{schema}" TO "{{name}}"|,
          ~s|GRANT SELECT ON ALL SEQUENCES IN SCHEMA "#{schema}" TO "{{name}}"|
        ] ++ writes(schema, level),
      "renew_statements" => [~s|ALTER ROLE "{{name}}" VALID UNTIL '{{expiration}}'|],
      "revocation_statements" => [
        """
        DO $$
        BEGIN
          IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '{{name}}') THEN
            ALTER ROLE "{{name}}" NOLOGIN;
            PERFORM pg_catalog.pg_terminate_backend(pid, 10000)
              FROM pg_catalog.pg_stat_activity WHERE usename = '{{name}}';
            DROP OWNED BY "{{name}}";
            DROP ROLE "{{name}}";
          END IF;
        END
        $$\
        """
      ]
    }
  end

  # #1075 decides whether a write session also executes the schema's invoker routines.
  defp writes(_schema, :read), do: []

  defp writes(schema, :write),
    do: [
      ~s|GRANT INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA "#{schema}" TO "{{name}}"|,
      ~s|GRANT USAGE ON ALL SEQUENCES IN SCHEMA "#{schema}" TO "{{name}}"|
    ]

  @doc """
  What OpenBao's connection to the binding's instance and the binding's two roles are written
  from, the password left out, as a digest the deployment's status keeps: a pass writes them again
  only when it changes.
  """
  @spec sessions_digest(t(), pos_integer()) :: String.t()
  def sessions_digest(binding, max_ttl) do
    written = [
      Map.delete(sessions_connection(binding.resource, ""), "password")
      | for(level <- [:read, :write], do: session_role(binding, level, max_ttl))
    ]

    :sha256
    |> :crypto.hash(:erlang.term_to_binary(written, [:deterministic]))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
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
  The rule that lets the application's pods reach its data resource on 5432 (D-55), and nothing
  else of `ehos-data`: an environment denies all egress otherwise.
  """
  @spec network_policy(t()) :: map()
  def network_policy(binding) do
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
        "egress" => [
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
        ]
      }
    }
  end

  @doc """
  The grants Job's name: the application's, and a digest of what it grants with and whether it
  pulls with a credential, so a changed binding, image or credential runs it again, and an
  unchanged one does not.
  """
  @spec job_name(t(), settings()) :: String.t()
  def job_name(binding, settings) do
    digest =
      :crypto.hash(
        :sha256,
        Enum.join(
          [
            binding.application,
            binding.resource,
            binding.schema,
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
  copy (D-59), and reaches the instance under the application's network rule. When the
  installation has a pull credential, its pod names the environment's copy, as a workload's pod
  does (D-55): EHOS's image is as private as an application's.
  """
  @spec grants_job(t(), settings()) :: map()
  def grants_job(binding, settings) do
    labels = Map.put(labels(binding), @application_label, binding.application)
    owner = role_name(binding, :owner)

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => job_name(binding, settings),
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
    pod = %{
      "restartPolicy" => "Never",
      "automountServiceAccountToken" => false,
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
            %{"name" => "PGHOST", "value" => "#{binding.resource}-rw.#{@data}.svc"},
            %{"name" => "PGPORT", "value" => "5432"},
            %{"name" => "PGDATABASE", "value" => "apps"},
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
        %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca"}},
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

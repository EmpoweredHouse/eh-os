defmodule Ehos.Operator.BindingTest do
  # D-54, D-55, D-59: what the operator makes for a deployment's data binding.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Binding

  @moduletag evidence: "D-54"

  doctest Binding

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ehos_ledger_production"
  }

  defp settings, do: Application.fetch_env!(:ehos, Ehos.Operator)[:environment]

  defp deployment(data) do
    %{"spec" => %{"application" => "ledger", "environment" => "production", "data" => data}}
  end

  describe "reading a deployment's binding" do
    test "takes its resource and schema" do
      assert Binding.from_deployment(
               deployment(%{"resource" => "shared", "schema" => "ehos_ledger_production"})
             ) == {:ok, @binding}
    end

    test "is none for a deployment that needs no database" do
      assert Binding.from_deployment(%{"spec" => %{"application" => "ledger"}}) == :none
    end

    test "refuses names the operator would not write into SQL or an object's name" do
      for data <- [
            %{"resource" => "shared"},
            %{"resource" => "Shared", "schema" => "ehos_ledger_production"},
            %{"resource" => "shared", "schema" => ~s|x"; DROP SCHEMA public; --|},
            %{"resource" => "shared", "schema" => String.duplicate("a", 58)}
          ] do
        assert {:error, _message} = Binding.from_deployment(deployment(data))
      end
    end

    # D-55: the schema is the application's in the environment, never another binding's.
    test "refuses a schema that is not ehos_<application>_<environment>, and names that reach API paths" do
      for schema <- ["ehos_payroll_production", "ledger_production"] do
        assert {:error, _message} =
                 Binding.from_deployment(
                   deployment(%{"resource" => "shared", "schema" => schema})
                 )
      end

      for {key, value} <- [{"application", "ledger/../x"}, {"environment", "Production"}] do
        resource =
          put_in(
            deployment(%{"resource" => "shared", "schema" => "ehos_ledger_production"}),
            ["spec", key],
            value
          )

        assert {:error, _message} = Binding.from_deployment(resource)
      end

      assert {:ok, %Binding{schema: "ehos_my_app_production_eu"}} =
               Binding.from_deployment(%{
                 "spec" => %{
                   "application" => "my-app",
                   "environment" => "production-eu",
                   "data" => %{"resource" => "shared", "schema" => "ehos_my_app_production_eu"}
                 }
               })
    end
  end

  describe "the roles" do
    test "log in with their connection limit, are kept when their object goes, and are nothing more" do
      for {role, limit} <- [owner: 5, app: 20] do
        manifest = Binding.database_role(@binding, role, settings())

        assert manifest["metadata"]["namespace"] == "ehos-data"
        assert manifest["metadata"]["labels"]["app.kubernetes.io/managed-by"] == "ehos-operator"

        assert %{
                 "cluster" => %{"name" => "shared"},
                 "name" => name,
                 "login" => true,
                 "connectionLimit" => ^limit,
                 "databaseRoleReclaimPolicy" => "retain",
                 "passwordSecret" => %{"name" => secret}
               } = manifest["spec"]

        assert name == "ehos_ledger_production_#{role}"
        assert secret == "ehos-role-ehos-ledger-production-#{role}"

        # D-149: the one membership the admission policy admits, the instance's reserved slots.
        assert manifest["spec"]["inRoles"] == ["pg_use_reserved_connections"]

        # Every attribute the admission policy refuses is absent.
        for key <- ~w(superuser createrole createdb replication bypassrls clientCertificate) do
          refute Map.has_key?(manifest["spec"], key)
        end
      end
    end

    # D-116: one per instance, the same name on each, and exactly what the admission policy admits.
    test "include the instance's managing role, which makes roles and ends their connections" do
      manifest = Binding.sessions_role("shared")

      assert manifest["metadata"]["name"] == "shared-ehos-sessions"
      assert manifest["metadata"]["namespace"] == "ehos-data"

      assert manifest["metadata"]["labels"] == %{
               "app.kubernetes.io/managed-by" => "ehos-operator",
               "ehos.empowered.house/resource" => "shared"
             }

      assert %{
               "cluster" => %{"name" => "shared"},
               "name" => "ehos_sessions",
               "login" => true,
               "createrole" => true,
               "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"],
               "connectionLimit" => 3,
               "databaseRoleReclaimPolicy" => "retain",
               "passwordSecret" => %{"name" => "ehos-sessions-shared"}
             } = manifest["spec"]

      for key <- ~w(superuser createdb replication bypassrls clientCertificate validUntil) do
        refute Map.has_key?(manifest["spec"], key)
      end

      password = Binding.sessions_password("shared", "secret")
      assert password["metadata"]["name"] == "ehos-sessions-shared"
      assert password["metadata"]["namespace"] == "ehos-data"
      assert password["metadata"]["labels"]["cnpg.io/reload"] == "true"
      assert password["stringData"] == %{"username" => "ehos_sessions", "password" => "secret"}
    end

    test "have their passwords in ehos-data, reloaded by CloudNativePG, and a copy in the environment" do
      data = Binding.password(@binding, :app, "secret", "ehos-data")
      copy = Binding.password(@binding, :app, "secret", "ehos-env-production")

      assert data["type"] == "kubernetes.io/basic-auth"
      assert data["metadata"]["labels"]["cnpg.io/reload"] == "true"
      refute Map.has_key?(copy["metadata"]["labels"], "cnpg.io/reload")

      for secret <- [data, copy] do
        assert secret["metadata"]["name"] == "ehos-role-ehos-ledger-production-app"
        assert secret["stringData"]["username"] == "ehos_ledger_production_app"
        assert secret["stringData"]["password"] == "secret"
      end

      # D-56: the copy also holds the workload's DATABASE_URL; ehos-data's holds only the password.
      refute Map.has_key?(data["stringData"], "uri")

      assert copy["stringData"]["uri"] ==
               "postgresql://ehos_ledger_production_app:secret@shared-rw.ehos-data.svc:5432/apps"
    end

    test "get a new, random password each time" do
      refute Binding.new_password() == Binding.new_password()
      assert byte_size(Binding.new_password()) >= 43
    end
  end

  test "the schema is an entry of the resource's apps, owned by its owner role, which is kept" do
    database = Binding.database("shared", [Binding.schema_entry(@binding)])

    assert database["metadata"]["name"] == "shared-apps"

    assert %{
             "cluster" => %{"name" => "shared"},
             "name" => "apps",
             "owner" => "apps_owner",
             "databaseReclaimPolicy" => "retain",
             "schemas" => [
               %{"name" => "ehos_ledger_production", "owner" => "ehos_ledger_production_owner"}
             ]
           } = database["spec"]
  end

  test "the application's pods reach its instance on 5432, and nothing else of ehos-data" do
    policy = Binding.network_policy(@binding)

    assert policy["metadata"]["namespace"] == "ehos-env-production"

    assert policy["spec"]["podSelector"] == %{
             "matchLabels" => %{"ehos.empowered.house/application" => "ledger"}
           }

    assert [%{"to" => [to], "ports" => [%{"port" => 5432, "protocol" => "TCP"}]}] =
             policy["spec"]["egress"]

    assert to["namespaceSelector"]["matchLabels"] == %{
             "kubernetes.io/metadata.name" => "ehos-data"
           }

    assert to["podSelector"]["matchLabels"]["cnpg.io/cluster"] == "shared"
  end

  describe "OpenBao's side of a session (D-116, D-159)" do
    @describetag evidence: "D-116"

    test "connects to the instance as its managing role, verifying it against the data CA" do
      assert Binding.sessions_connection("shared", "pw") == %{
               "plugin_name" => "postgresql-database-plugin",
               "connection_url" =>
                 "host=shared-rw.ehos-data.svc port=5432 dbname=apps user={{username}} " <>
                   "password={{password}} sslmode=verify-full " <>
                   "sslrootcert=/openbao/data-ca/ca.crt connect_timeout=3",
               "username" => "ehos_sessions",
               "password" => "pw",
               "verify_connection" => true,
               "max_open_connections" => 2,
               "max_idle_connections" => 1,
               "password_authentication" => "scram-sha-256",
               "username_template" => "ehos_s_{{random 20 | lowercase}}",
               "allowed_roles" => ["ehos_*_read", "ehos_*_write"]
             }
    end

    test "a read role reads the schema, and ends without naming it" do
      role = Binding.session_role(@binding, :read, 28_800)

      assert Binding.session_role_name(@binding, :read) == "ehos_ledger_production_read"
      assert role["db_name"] == "shared"
      assert {role["default_ttl"], role["max_ttl"]} == {3_600, 28_800}

      assert role["creation_statements"] == [
               ~s|CREATE ROLE "{{name}}" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}' CONNECTION LIMIT 3|,
               ~s|GRANT "{{name}}" TO ehos_sessions WITH INHERIT TRUE, SET FALSE|,
               ~s|ALTER ROLE "{{name}}" SET search_path = "ehos_ledger_production"|,
               ~s|ALTER ROLE "{{name}}" SET statement_timeout = '5min'|,
               ~s|ALTER ROLE "{{name}}" SET lock_timeout = '5s'|,
               ~s|ALTER ROLE "{{name}}" SET idle_in_transaction_session_timeout = '1min'|,
               ~s|GRANT USAGE ON SCHEMA "ehos_ledger_production" TO "{{name}}"|,
               ~s|GRANT SELECT ON ALL TABLES IN SCHEMA "ehos_ledger_production" TO "{{name}}"|,
               ~s|GRANT SELECT ON ALL SEQUENCES IN SCHEMA "ehos_ledger_production" TO "{{name}}"|
             ]

      assert role["renew_statements"] == [~s|ALTER ROLE "{{name}}" VALID UNTIL '{{expiration}}'|]

      # One block that does nothing for a role already gone, and names no schema.
      assert role["revocation_statements"] == [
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
    end

    test "a write role also writes rows and uses the sequences, and makes nothing" do
      read = Binding.session_role(@binding, :read, 28_800)
      write = Binding.session_role(@binding, :write, 28_800)

      assert write["creation_statements"] --
               read["creation_statements"] == [
               ~s|GRANT INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA "ehos_ledger_production" TO "{{name}}"|,
               ~s|GRANT USAGE ON ALL SEQUENCES IN SCHEMA "ehos_ledger_production" TO "{{name}}"|
             ]

      assert write["revocation_statements"] == read["revocation_statements"]
    end

    test "lasts an hour unless the ceiling is lower, and its digest follows the ceiling" do
      assert Binding.session_role(@binding, :read, 1_800)["default_ttl"] == 1_800

      refute Binding.sessions_digest(@binding, 28_800) ==
               Binding.sessions_digest(@binding, 7_200)

      assert Binding.sessions_digest(@binding, 28_800) ==
               Binding.sessions_digest(@binding, 28_800)
    end
  end

  describe "the grants Job" do
    test "runs EHOS's image by digest, as the owner, verifying the server against the data CA" do
      job = Binding.grants_job(@binding, settings())
      [container] = job["spec"]["template"]["spec"]["containers"]
      env = Map.new(container["env"], &{&1["name"], &1["value"] || &1["valueFrom"]})

      assert container["image"] == settings().image
      assert env["PGUSER"] == "ehos_ledger_production_owner"
      assert env["PGHOST"] == "shared-rw.ehos-data.svc"

      assert env["PGPASSWORD"] == %{
               "secretKeyRef" => %{
                 "name" => "ehos-role-ehos-ledger-production-owner",
                 "key" => "password"
               }
             }

      assert env["PGSSLROOTCERT"] == "/etc/ehos/data-ca/ca.crt"

      assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca"}} in job["spec"][
               "template"
             ]["spec"]["volumes"]

      # Its pod is the application's, which the network rule admits to the instance.
      assert job["spec"]["template"]["metadata"]["labels"]["ehos.empowered.house/application"] ==
               "ledger"
    end

    test "runs as Pod Security restricted requires, with no service account token" do
      spec = Binding.grants_job(@binding, settings())["spec"]["template"]["spec"]
      [container] = spec["containers"]

      assert spec["automountServiceAccountToken"] == false
      assert spec["securityContext"]["runAsNonRoot"] == true
      assert spec["securityContext"]["seccompProfile"] == %{"type" => "RuntimeDefault"}
      assert container["securityContext"]["allowPrivilegeEscalation"] == false
      assert container["securityContext"]["capabilities"] == %{"drop" => ["ALL"]}
      assert container["resources"]["requests"]["memory"]
      assert container["resources"]["limits"]["memory"]
    end

    # D-143 (#1039): both Jobs run as their environment's class, and as none without one.
    test "run as the environment's PriorityClass" do
      for {type, class} <- [production: "ehos-production", ephemeral: "ehos-ephemeral", nil: nil],
          binding = %{@binding | environment_type: type},
          job <- [
            Binding.grants_job(binding, settings()),
            Binding.reclaim_job(binding, settings())
          ] do
        assert job["spec"]["template"]["spec"]["priorityClassName"] == class
      end

      # A chart before D-143 installs no class, and names none.
      settings = %{settings() | priority: nil}
      job = Binding.grants_job(%{@binding | environment_type: :production}, settings)
      refute Map.has_key?(job["spec"]["template"]["spec"], "priorityClassName")
    end

    # #586: on the node's disk, a scratch volume bounded by the installation's size, in both Jobs.
    test "writes to a /tmp of at most the installation's size" do
      settings = %{settings() | tmp_size_limit: "64Mi"}

      for job <- [Binding.grants_job(@binding, settings), Binding.reclaim_job(@binding, settings)] do
        spec = job["spec"]["template"]["spec"]

        assert %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "64Mi"}} in spec["volumes"]
        assert %{"name" => "tmp", "mountPath" => "/tmp"} in hd(spec["containers"])["volumeMounts"]
      end
    end

    test "is named within a Job's 63 characters, for an application's longest name" do
      long = %{@binding | application: String.duplicate("a", 63)}
      assert String.length(Binding.job_name(long, settings())) <= 63

      refute Binding.job_name(long, settings()) ==
               Binding.job_name(%{long | application: String.duplicate("a", 62)}, settings())
    end

    test "pulls EHOS's image with the environment's copy of the pull credential, when there is one" do
      spec = Binding.grants_job(@binding, settings())["spec"]["template"]["spec"]
      refute Map.has_key?(spec, "imagePullSecrets")

      with_credential = %{settings() | pull_credential: "/etc/ehos/pull/.dockerconfigjson"}
      spec = Binding.grants_job(@binding, with_credential)["spec"]["template"]["spec"]
      assert spec["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
    end

    test "is deleted, with its pod, an hour after it finishes" do
      assert Binding.grants_job(@binding, settings())["spec"]["ttlSecondsAfterFinished"] == 3_600
    end

    test "is named after what it grants with, so a change runs it again" do
      name = Binding.job_name(@binding, settings())

      assert name =~ ~r/\Aehos-grants-ledger-[0-9a-f]{10}\z/
      assert Binding.job_name(@binding, settings()) == name
      refute Binding.job_name(%{@binding | resource: "other"}, settings()) == name

      # One made before the installation had a pull credential is not taken for one that has it.
      with_credential = %{settings() | pull_credential: "/etc/ehos/pull/.dockerconfigjson"}
      refute Binding.job_name(@binding, with_credential) == name

      refute Binding.job_name(@binding, %{
               settings()
               | image: "x@sha256:" <> String.duplicate("f", 64)
             }) == name
    end
  end
end

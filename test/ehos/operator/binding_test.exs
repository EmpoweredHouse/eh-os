defmodule Ehos.Operator.BindingTest do
  # D-54, D-55, D-59: what the operator makes for a deployment's data binding.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Binding

  @moduletag evidence: "D-54"

  doctest Binding

  # D-224: what adds a directory before the release's lib/ in the code server's path, names where
  # the boot reads `.erlang`, or loads a native library. The chart's `image_code_path_test.yaml`
  # lists every other place that holds the same names: change them together.
  @code_path_variables ~r/\A(ERL_.*|ELIXIR_ERL_OPTIONS|RELEASE_.*|LD_.*|HOME|XDG_CONFIG_HOME)\z/

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ehos_ledger_production"
  }

  # The uid of the instance's Cluster, which the grants Job's name carries (#1536).
  @instance_uid "5e55105e-0000-4000-8000-000000000000"

  defp settings, do: Ehos.OperatorSettings.environment()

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

    # D-171: a session's role is made a member of one; the admission policy admits a group only so.
    test "include two groups, which do not log in, hold no password and are kept" do
      for {group, purpose} <- [
            read: "group: reads its tables, for a session's role",
            write: "group: reads and writes its rows, for a session's role"
          ] do
        assert Binding.group_role(@binding, group) == %{
                 "apiVersion" => "postgresql.cnpg.io/v1",
                 "kind" => "DatabaseRole",
                 "metadata" => %{
                   "name" => "ehos-ledger-production-#{group}",
                   "namespace" => "ehos-data",
                   "labels" => %{
                     "app.kubernetes.io/managed-by" => "ehos-operator",
                     "ehos.empowered.house/environment" => "production",
                     "ehos.empowered.house/application" => "ledger"
                   }
                 },
                 "spec" => %{
                   "cluster" => %{"name" => "shared"},
                   "name" => "ehos_ledger_production_#{group}",
                   "comment" => "EHOS: ledger in production, #{purpose}",
                   "login" => false,
                   "inRoles" => [],
                   "disablePassword" => true,
                   "databaseRoleReclaimPolicy" => "retain"
                 }
               }
      end
    end

    # D-100: an ephemeral binding's groups are dropped with its roles, so say so from the start.
    test "carry the reclaim label on an ephemeral binding, as its roles do" do
      binding = %{@binding | reclaim: true}

      for group <- Binding.groups() do
        labels = Binding.group_role(binding, group)["metadata"]["labels"]
        assert labels["ehos.empowered.house/reclaim"] == "delete"

        assert labels ==
                 Binding.database_role(binding, :app, settings())["metadata"]["labels"]
      end
    end

    # D-171: one per instance, the same name on each, and exactly what the admission policy admits.
    test "include the instance's managing role, disarmed and dropped with its object" do
      manifest = Binding.sessions_role_disarmed("shared")

      assert manifest == %{
               "apiVersion" => "postgresql.cnpg.io/v1",
               "kind" => "DatabaseRole",
               "metadata" => %{
                 "name" => "shared-ehos-sessions",
                 "namespace" => "ehos-data",
                 "labels" => %{
                   "app.kubernetes.io/managed-by" => "ehos-operator",
                   "ehos.empowered.house/resource" => "shared"
                 }
               },
               "spec" => %{
                 "cluster" => %{"name" => "shared"},
                 "name" => "ehos_sessions",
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

    test "have their passwords in ehos-data, reloaded by CloudNativePG, and a copy in the environment" do
      data = Binding.password(@binding, :app, "secret", "ehos-data", settings())
      copy = Binding.password(@binding, :app, "secret", "ehos-env-production", settings())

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
    policy = Binding.network_policy(@binding, settings())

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

  # D-170: a database outside the installation, where the chart's entry says it is.
  describe "a binding on a database outside the installation" do
    test "connects to the entry's host, port and database" do
      assert Binding.uri(@binding, :app, "secret", outside()) ==
               "postgresql://ehos_ledger_production_app:secret@billing-db.example.com:6432/billing"
    end

    test "keeps a password with a URL's reserved characters whole, as Ecto reads it back" do
      password = "p/w#1@:x y%"
      uri = Binding.uri(@binding, :app, password, outside())

      assert uri ==
               "postgresql://ehos_ledger_production_app:p%2Fw%231%40%3Ax%20y%25@billing-db.example.com:6432/billing"

      assert Ecto.Repo.Supervisor.parse_url(uri)[:password] == password
    end

    test "reaches the entry's address ranges on its port, and nothing else" do
      assert Binding.network_policy(@binding, outside())["spec"]["egress"] == [
               %{
                 "to" => [
                   %{"ipBlock" => %{"cidr" => "10.20.0.0/24"}},
                   %{"ipBlock" => %{"cidr" => "10.30.0.0/24"}}
                 ],
                 "ports" => [%{"port" => 6432, "protocol" => "TCP"}]
               }
             ]
    end

    test "runs the grants and reclaim Jobs against it, verifying it against its own CA" do
      for job <- [
            Binding.grants_job(@binding, outside(), "ehos-provision-ledger-0123456789"),
            Binding.reclaim_job(@binding, outside())
          ] do
        spec = job["spec"]["template"]["spec"]
        env = Map.new(hd(spec["containers"])["env"], &{&1["name"], &1["value"]})

        assert %{
                 "PGHOST" => "billing-db.example.com",
                 "PGPORT" => "6432",
                 "PGDATABASE" => "billing",
                 "PGSSLROOTCERT" => "/etc/ehos/data-ca/ca.crt",
                 "PGCHANNELBINDING" => "require"
               } = env

        assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca-shared"}} in spec[
                 "volumes"
               ]
      end
    end

    # D-240: the entry's value, which the installer lowers for a database behind a proxy.
    test "gives the grants and reclaim Jobs the entry's channel binding" do
      for binding <- [:prefer, :disable],
          job <- [
            Binding.grants_job(@binding, outside(binding), "ehos-provision-ledger-0123456789"),
            Binding.reclaim_job(@binding, outside(binding))
          ] do
        env = Map.new(hd(job["spec"]["template"]["spec"]["containers"])["env"], &{&1["name"], &1})

        assert env["PGCHANNELBINDING"] == %{
                 "name" => "PGCHANNELBINDING",
                 "value" => Atom.to_string(binding)
               }
      end
    end
  end

  defp outside(channel_binding \\ :require) do
    %{
      settings()
      | external_resources: %{
          "shared" => %{
            version: 17,
            host: "billing-db.example.com",
            port: 6432,
            database: "billing",
            address_ranges: ["10.20.0.0/24", "10.30.0.0/24"],
            managing_role_secret: "billing-managing-role",
            administrator_role: nil,
            gone: false,
            channel_binding: channel_binding
          }
        }
    }
  end

  describe "the grants Job" do
    test "runs EHOS's image by digest, as the owner, verifying the server against the data CA" do
      job = Binding.grants_job(@binding, settings(), @instance_uid)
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
      # D-240: a data instance requires channel binding.
      assert env["PGCHANNELBINDING"] == "require"

      assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca"}} in job["spec"][
               "template"
             ]["spec"]["volumes"]

      # Its pod is the application's, which the network rule admits to the instance.
      assert job["spec"]["template"]["metadata"]["labels"]["ehos.empowered.house/application"] ==
               "ledger"
    end

    test "runs as Pod Security restricted requires, with no service account token" do
      spec = Binding.grants_job(@binding, settings(), @instance_uid)["spec"]["template"]["spec"]
      [container] = spec["containers"]

      assert spec["automountServiceAccountToken"] == false
      assert spec["securityContext"]["runAsNonRoot"] == true
      assert spec["securityContext"]["seccompProfile"] == %{"type" => "RuntimeDefault"}
      assert container["securityContext"]["allowPrivilegeEscalation"] == false
      assert container["securityContext"]["capabilities"] == %{"drop" => ["ALL"]}
      assert container["resources"]["requests"]["memory"]
      assert container["resources"]["limits"]["memory"]
    end

    # D-224: the code server looks for a module in the working directory and in $ERL_LIBS before
    # the release's lib/. Both Jobs run in the image's /app, its WORKDIR, which root owns, read-only.
    test "run in the release's own directory, on a read-only root filesystem, with no code path of its own" do
      for job <- [
            Binding.grants_job(@binding, settings(), @instance_uid),
            Binding.reclaim_job(@binding, settings())
          ] do
        [container] = job["spec"]["template"]["spec"]["containers"]

        refute Map.has_key?(job["spec"]["template"]["spec"], "initContainers")
        assert container["securityContext"]["readOnlyRootFilesystem"] == true
        assert Map.take(container, ["workingDir", "envFrom"]) == %{}
        refute Enum.any?(container["env"], &(&1["name"] =~ @code_path_variables))
        refute Enum.any?(container["volumeMounts"], &(&1["mountPath"] =~ ~r{\A/app(/|\z)}))
      end
    end

    # D-143 (#1039): both Jobs run as their environment's class, and as none without one.
    test "run as the environment's PriorityClass" do
      for {type, class} <- [production: "ehos-production", ephemeral: "ehos-ephemeral", nil: nil],
          binding = %{@binding | environment_type: type},
          job <- [
            Binding.grants_job(binding, settings(), @instance_uid),
            Binding.reclaim_job(binding, settings())
          ] do
        assert job["spec"]["template"]["spec"]["priorityClassName"] == class
      end

      # A chart before D-143 installs no class, and names none.
      settings = %{settings() | priority: nil}

      job =
        Binding.grants_job(%{@binding | environment_type: :production}, settings, @instance_uid)

      refute Map.has_key?(job["spec"]["template"]["spec"], "priorityClassName")
    end

    # #586: on the node's disk, a scratch volume bounded by the installation's size, in both Jobs.
    test "writes to a /tmp of at most the installation's size" do
      settings = %{settings() | tmp_size_limit: "64Mi"}

      for job <- [
            Binding.grants_job(@binding, settings, @instance_uid),
            Binding.reclaim_job(@binding, settings)
          ] do
        spec = job["spec"]["template"]["spec"]

        assert %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "64Mi"}} in spec["volumes"]
        assert %{"name" => "tmp", "mountPath" => "/tmp"} in hd(spec["containers"])["volumeMounts"]
      end
    end

    test "is named within a Job's 63 characters, for an application's longest name" do
      long = %{@binding | application: String.duplicate("a", 63)}
      assert String.length(Binding.job_name(long, settings(), @instance_uid)) <= 63

      refute Binding.job_name(long, settings(), @instance_uid) ==
               Binding.job_name(
                 %{long | application: String.duplicate("a", 62)},
                 settings(),
                 @instance_uid
               )
    end

    test "pulls EHOS's image with the environment's copy of the pull credential, when there is one" do
      spec = Binding.grants_job(@binding, settings(), @instance_uid)["spec"]["template"]["spec"]
      refute Map.has_key?(spec, "imagePullSecrets")

      with_credential = %{settings() | pull_credential: "/etc/ehos/pull/.dockerconfigjson"}

      spec =
        Binding.grants_job(@binding, with_credential, @instance_uid)["spec"]["template"]["spec"]

      assert spec["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
    end

    test "is deleted, with its pod, an hour after it finishes" do
      assert Binding.grants_job(@binding, settings(), @instance_uid)["spec"][
               "ttlSecondsAfterFinished"
             ] == 3_600
    end

    test "is named after what it grants with, so a change runs it again" do
      name = Binding.job_name(@binding, settings(), @instance_uid)

      assert name =~ ~r/\Aehos-grants-ledger-[0-9a-f]{10}\z/
      assert Binding.job_name(@binding, settings(), @instance_uid) == name
      refute Binding.job_name(%{@binding | resource: "other"}, settings(), @instance_uid) == name

      # One made before the installation had a pull credential is not taken for one that has it.
      with_credential = %{settings() | pull_credential: "/etc/ehos/pull/.dockerconfigjson"}
      refute Binding.job_name(@binding, with_credential, @instance_uid) == name

      refute Binding.job_name(
               @binding,
               %{
                 settings()
                 | image: "x@sha256:" <> String.duplicate("f", 64)
               },
               @instance_uid
             ) == name

      # #1536: an instance made again under its name has no grants, and another uid.
      refute Binding.job_name(@binding, settings(), "a-later-uid") == name
    end
  end
end

defmodule Ehos.Cluster.OperatorDataAccessTest do
  # D-54, D-55, D-59: in ehos-data the operator writes database roles, the database's schemas and
  # the roles' passwords, and nothing more; it never reads a Secret there, where the client CA's
  # key is. Each request is made as its service account, with --dry-run=server where nothing
  # should be written, and each refusal names the layer that refuses it.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.Binding

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  @writes "ehos-operator-writes"
  @data "ehos-data"
  @instance "shared"

  # The names are billing's in production, which no test deploys: the first deployment test leaves
  # ledger's there, and a dry run of a create would find its objects.

  setup do
    %{operator: service_account("operator")}
  end

  test "reads no Secret in ehos-data, and creates and deletes only its roles' passwords", %{
    operator: operator,
    tmp_dir: dir
  } do
    refute can_i?(operator, "get", "secrets", @data)
    refute can_i?(operator, "list", "secrets", @data)
    refute can_i?(operator, "watch", "secrets", @data)
    assert can_i?(operator, "create", "secrets", @data)

    assert :allowed =
             create_as(operator, @data, password("ehos-role-ehos-billing-production-app"), dir)

    # CloudNativePG's own Secrets, the client CA's key among them, are out of its reach.
    assert {:denied, @writes} = create_as(operator, @data, password("shared-ca"), dir)

    assert {:denied, @writes} =
             create_as(operator, @data, unlabelled(password("ehos-role-x-app")), dir)

    assert {:denied, @writes} =
             as(operator, ["-n", @data, "delete", "secret", "#{@instance}-ca", "--dry-run=server"])

    # D-116: the managing role's password is created once and never replaced (#1073). The one
    # deleted is the test's, made as the operator writes it, for an instance that does not exist.
    sessions = "ehos-sessions-cluster-test-#{System.unique_integer([:positive])}"
    assert :allowed = create_as(operator, @data, password(sessions), dir)

    assert {_output, 0} = kubectl(["-n", @data, "create", "-f", write!(password(sessions), dir)])
    on_exit(fn -> kubectl(["-n", @data, "delete", "secret", sessions, "--wait=false"]) end)

    assert {:denied, @writes} =
             as(operator, ["-n", @data, "delete", "secret", sessions, "--dry-run=server"])
  end

  # CloudNativePG's own validation refuses a role with `ensure: absent`, a reserved role's name
  # and a database named postgres, before the policy sees them.
  test "writes a database role that logs in with a connection limit, and nothing more", %{
    operator: operator,
    tmp_dir: dir
  } do
    assert :allowed = create_as(operator, @data, role("ehos_billing_production_app"), dir)
    assert :allowed = create_as(operator, @data, role("ehos_billing_production_owner"), dir)

    for {why, answer} <-
          [
            superuser: role("ehos_x_app", %{"superuser" => true}),
            createrole: role("ehos_x_app", %{"createrole" => true}),
            createdb: role("ehos_x_app", %{"createdb" => true}),
            replication: role("ehos_x_app", %{"replication" => true}),
            bypassrls: role("ehos_x_app", %{"bypassrls" => true}),
            membership: role("ehos_x_app", %{"inRoles" => ["apps_owner"]}),
            client_certificate: role("ehos_x_app", %{"clientCertificate" => %{}}),
            no_limit: Map.update!(role("ehos_x_app"), "spec", &Map.delete(&1, "connectionLimit")),
            no_login: role("ehos_x_app", %{"login" => false}),
            dropped_with_its_object:
              role("ehos_x_app", %{"databaseRoleReclaimPolicy" => "delete"}),
            expiring: role("ehos_x_app", %{"validUntil" => "2026-10-01T00:00:00Z"}),
            another_password:
              role("ehos_x_app", %{"passwordSecret" => %{"name" => "shared-app"}}),
            apps_owner: role("apps_owner"),
            not_an_applications: role("reader"),
            # D-63: a role EHOS did not name, which a server it does not run may already have.
            not_ehos: role("billing_app"),
            # Nor one schema_name/2 could not make: an application's name starts with a letter.
            nothing_after_the_prefix: role("ehos__app"),
            unlabelled: unlabelled(role("ehos_x_app"))
          ]
          |> each_created_as(operator, dir) do
      assert {:denied, @writes} == answer, "a database role with #{why} was admitted"
    end

    # CloudNativePG reserves these names itself; the policy refuses them too, whichever answers.
    for {name, answer} <-
          [
            "streaming_replica",
            "postgres",
            "pg_database_owner",
            "cnpg_pooler_pgbouncer_app"
          ]
          |> Enum.map(&{&1, role(&1)})
          |> each_created_as(operator, dir) do
      refute answer == :allowed, "#{name} was admitted"
    end
  end

  # D-116, D-149: the instance's managing role, exactly as the operator writes it, and an
  # application's roles taking the connections the instance keeps for them. The managing role is
  # written for an instance that does not exist, as the shared instance's is the operator's already.
  test "writes the managing role with exactly its attributes, and the reserved connections' membership",
       %{operator: operator, tmp_dir: dir} do
    instance = "cluster-test-#{System.unique_integer([:positive])}"
    sessions = Binding.sessions_role(instance)

    assert :allowed = create_as(operator, @data, sessions, dir)

    # D-150: its object is deleted once CloudNativePG has made the role, which it keeps; another
    # object naming ehos_sessions is not, nor one that would drop the role. Made by the test, for a
    # cluster that does not exist, so CloudNativePG touches no real role.
    misnamed = put_in(sessions, ["metadata", "name"], "#{instance}-other")
    # Its own name, for another instance, so only the reclaim policy tells it apart.
    other = "#{instance}x"

    dropped =
      other
      |> Binding.sessions_role()
      |> put_in(["spec", "databaseRoleReclaimPolicy"], "delete")

    for manifest <- [sessions, misnamed, dropped] do
      assert {_output, 0} = kubectl(["-n", @data, "create", "-f", write!(manifest, dir)])
      object = manifest["metadata"]["name"]

      on_exit(fn ->
        kubectl(["-n", @data, "delete", "databaserole", object, "--wait=false"])
      end)
    end

    assert :allowed = delete_as(operator, sessions)
    assert {:denied, @writes} = delete_as(operator, misnamed)
    assert {:denied, @writes} = delete_as(operator, dropped)

    assert :allowed =
             create_as(
               operator,
               @data,
               role("ehos_billing_production_app", %{
                 "inRoles" => ["pg_use_reserved_connections"]
               }),
               dir
             )

    for {why, answer} <-
          [
            another_name: put_in(sessions, ["spec", "name"], "ehos_x_app"),
            another_object: put_in(sessions, ["metadata", "name"], "#{instance}-other"),
            another_instance: put_in(sessions, ["spec", "cluster", "name"], "#{instance}x"),
            another_password:
              put_in(sessions, ["spec", "passwordSecret", "name"], "ehos-role-ehos-x-app"),
            superuser: put_in(sessions, ["spec", "superuser"], true),
            createdb: put_in(sessions, ["spec", "createdb"], true),
            replication: put_in(sessions, ["spec", "replication"], true),
            bypassrls: put_in(sessions, ["spec", "bypassrls"], true),
            no_createrole: put_in(sessions, ["spec", "createrole"], false),
            more_connections: put_in(sessions, ["spec", "connectionLimit"], 4),
            another_membership:
              put_in(sessions, ["spec", "inRoles"], ["pg_signal_backend", "apps_owner"]),
            a_further_membership:
              update_in(sessions, ["spec", "inRoles"], &(&1 ++ ["pg_read_all_data"])),
            no_signal: put_in(sessions, ["spec", "inRoles"], ["pg_use_reserved_connections"]),
            expiring: put_in(sessions, ["spec", "validUntil"], "2026-10-01T00:00:00Z"),
            dropped_with_its_object:
              put_in(sessions, ["spec", "databaseRoleReclaimPolicy"], "delete"),
            unlabelled: unlabelled(sessions),
            # An application's roles have no other membership, nor the managing role's.
            application_signals: role("ehos_x_app", %{"inRoles" => ["pg_signal_backend"]}),
            application_makes_roles:
              role("ehos_x_app", %{
                "createrole" => true,
                "inRoles" => ["pg_use_reserved_connections"]
              })
          ]
          |> each_created_as(operator, dir) do
      assert {:denied, @writes} == answer, "a database role with #{why} was admitted"
    end
  end

  # D-100: only a role made labelled to be reclaimed may be changed to be dropped with its object,
  # and the label never changes, so a production role cannot be given it. The objects are made for
  # the test, for a cluster that does not exist, so CloudNativePG touches no real role.
  test "drops with its object only a role made labelled to be reclaimed", %{
    operator: operator,
    tmp_dir: dir
  } do
    {key, value} = Binding.reclaim_label()
    suffix = System.unique_integer([:positive])

    [kept, reclaimed] =
      for {name, labels} <- [
            {"ehos_k#{suffix}_x_app", labels()},
            {"ehos_r#{suffix}_x_app", Map.put(labels(), key, value)}
          ] do
        manifest =
          name
          |> role()
          |> put_in(["metadata", "labels"], labels)
          |> put_in(["spec", "cluster", "name"], "cluster-test-#{suffix}")

        assert {_output, 0} =
                 kubectl(["--as", operator, "-n", @data, "create", "-f", write!(manifest, dir)])

        object = manifest["metadata"]["name"]

        on_exit(fn ->
          kubectl(["-n", @data, "delete", "databaserole", object, "--wait=false"])
        end)

        manifest
      end

    # As the operator changes a role: a merge patch, the only write its Role gives it but create.
    dropped = %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}}
    labelled = %{"metadata" => %{"labels" => %{key => value}}}
    unlabelled = %{"metadata" => %{"labels" => %{key => nil}}}

    assert :allowed = patch_as(operator, reclaimed, dropped)
    assert {:denied, @writes} = patch_as(operator, kept, dropped)
    assert {:denied, @writes} = patch_as(operator, kept, Map.merge(dropped, labelled))
    assert {:denied, @writes} = patch_as(operator, kept, labelled)
    assert {:denied, @writes} = patch_as(operator, reclaimed, unlabelled)

    # A kept role's object is never deleted, so it cannot be made again, labelled, for the same
    # role; a labelled one's is, once it is made dropped with it.
    for manifest <- [kept, reclaimed] do
      assert {:denied, @writes} = delete_as(operator, manifest)
    end

    assert {_output, 0} =
             kubectl(
               ["--as", operator, "-n", @data, "patch", "databaserole"] ++
                 [reclaimed["metadata"]["name"], "--type=merge", "-p", Jason.encode!(dropped)]
             )

    assert :allowed = delete_as(operator, reclaimed)
  end

  test "writes only apps, never asks a schema dropped, and changes none it keeps",
       %{operator: operator, tmp_dir: dir} do
    assert :allowed = create_as(operator, @data, database(["ehos_billing_production"]), dir)

    for {why, answer} <-
          [
            another_database: put_in(database([]), ["spec", "name"], "ledger"),
            another_owner:
              put_in(database([]), ["spec", "owner"], "ehos_billing_production_owner"),
            template: put_in(database([]), ["spec", "isTemplate"], true),
            dropped: put_in(database([]), ["spec", "ensure"], "absent"),
            dropped_with_its_object:
              put_in(database([]), ["spec", "databaseReclaimPolicy"], "delete"),
            extension: put_in(database([]), ["spec", "extensions"], [%{"name" => "dblink"}]),
            schema_dropped:
              put_in(database([]), ["spec", "schemas"], [
                %{
                  "name" => "ehos_billing_production",
                  "owner" => "ehos_billing_production_owner",
                  "ensure" => "absent"
                }
              ]),
            # CloudNativePG would give PostgreSQL's own schemas to the role named.
            public: put_in(database([]), ["spec", "schemas"], schemas(["public"])),
            information_schema:
              put_in(database([]), ["spec", "schemas"], schemas(["information_schema"])),
            reserved_schema: put_in(database([]), ["spec", "schemas"], schemas(["pg_x"])),
            # D-63: a schema EHOS did not name, owned by a role it did not either.
            not_ehos: put_in(database([]), ["spec", "schemas"], schemas(["billing"])),
            tablespace: put_in(database([]), ["spec", "tablespace"], "elsewhere"),
            connection_limit: put_in(database([]), ["spec", "connectionLimit"], 0),
            schema_given_away:
              put_in(database([]), ["spec", "schemas"], [
                %{"name" => "ehos_billing_production", "owner" => "ehos_payroll_production_owner"}
              ])
          ]
          |> each_created_as(operator, dir) do
      assert {:denied, @writes} == answer, "a database with #{why} was admitted"
    end

    # An update may add a schema, and keeps every one there was unchanged or removes its entry, as
    # the reclaim does before it drops the schema (D-100). The object is made for the test, for a cluster that
    # does not exist, so CloudNativePG touches no real database.
    name = "cluster-test-#{System.unique_integer([:positive])}"
    existing = put_in(database(["ehos_a_x"]), ["metadata", "name"], name)
    existing = put_in(existing, ["spec", "cluster", "name"], name)

    assert {_output, 0} =
             kubectl(["--as", operator, "-n", @data, "create", "-f", write!(existing, dir)])

    on_exit(fn -> kubectl(["-n", @data, "delete", "database", name, "--wait=false"]) end)

    added = put_in(existing, ["spec", "schemas"], schemas(["ehos_a_x", "ehos_b_x"]))
    removed = put_in(existing, ["spec", "schemas"], schemas(["ehos_b_x"]))

    # A kept entry given to another role, which would hand its data over (D-55).
    changed =
      put_in(existing, ["spec", "schemas"], [
        %{"name" => "ehos_a_x", "owner" => "ehos_b_x_owner"}
      ])

    assert :allowed = replace_as(operator, added, dir)
    assert {:denied, @writes} = replace_as(operator, changed, dir)
    assert :allowed = replace_as(operator, removed, dir)

    # A database is never deleted; a role is, once its schema is dropped (D-100).
    refute can_i?(operator, "delete", "databases.postgresql.cnpg.io", @data)
    assert can_i?(operator, "delete", "databaseroles.postgresql.cnpg.io", @data)
  end

  # Each case with what the API server answers its manifest, asked in one go (#978).
  defp each_created_as(cases, user, dir) do
    {names, manifests} = Enum.unzip(cases)
    Enum.zip(names, create_each_as(user, @data, manifests, dir))
  end

  defp replace_as(user, manifest, dir),
    do:
      as(user, [
        "-n",
        @data,
        "apply",
        "--server-side",
        "--force-conflicts",
        "--dry-run=server",
        "--field-manager",
        "ehos-operator",
        "-f",
        write!(manifest, dir)
      ])

  defp patch_as(user, %{"metadata" => %{"name" => name}}, patch),
    do:
      as(user, [
        "-n",
        @data,
        "patch",
        "databaserole",
        name,
        "--type=merge",
        "-p",
        Jason.encode!(patch),
        "--dry-run=server"
      ])

  defp delete_as(user, %{"metadata" => %{"name" => name}}),
    do: as(user, ["-n", @data, "delete", "databaserole", name, "--dry-run=server"])

  defp password(name) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{"name" => name, "labels" => labels()},
      "stringData" => %{"username" => "x", "password" => "not-a-password"}
    }
  end

  defp role(name, spec \\ %{}) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{"name" => String.replace(name, "_", "-"), "labels" => labels()},
      "spec" =>
        Map.merge(
          %{
            "cluster" => %{"name" => @instance},
            "name" => name,
            "login" => true,
            "connectionLimit" => 10,
            "databaseRoleReclaimPolicy" => "retain",
            "passwordSecret" => %{"name" => "ehos-role-" <> String.replace(name, "_", "-")}
          },
          spec
        )
    }
  end

  defp database(schemas) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Database",
      "metadata" => %{"name" => "#{@instance}-apps-test", "labels" => labels()},
      "spec" => %{
        "cluster" => %{"name" => @instance},
        "name" => "apps",
        "owner" => "apps_owner",
        "databaseReclaimPolicy" => "retain",
        "schemas" => schemas(schemas)
      }
    }
  end

  defp schemas(names), do: for(name <- names, do: %{"name" => name, "owner" => name <> "_owner"})

  defp labels, do: %{"app.kubernetes.io/managed-by" => "ehos-operator"}

  defp unlabelled(manifest), do: put_in(manifest, ["metadata", "labels"], %{})
end

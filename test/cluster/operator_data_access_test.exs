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

    assert create_as(operator, @data, password("ehos-role-ehos-billing-production-app"), dir) ==
             :allowed

    # CloudNativePG's own Secrets, the client CA's key among them, are out of its reach.
    assert {:denied, @writes} = create_as(operator, @data, password("shared-ca"), dir)

    assert {:denied, @writes} =
             create_as(operator, @data, unlabelled(password("ehos-role-x-app")), dir)

    assert {:denied, @writes} =
             as(operator, ["-n", @data, "delete", "secret", "#{@instance}-ca", "--dry-run=server"])

    # D-171: the managing role's password, which 0.24.0 to 0.28.0 made, is never made again, nor
    # deleted: the installation administrator deletes it. The one there is the test's, for an
    # instance that does not exist.
    sessions = "ehos-sessions-cluster-test-#{System.unique_integer([:positive])}"
    assert {:denied, @writes} = create_as(operator, @data, password(sessions), dir)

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
    assert create_as(operator, @data, role("ehos_billing_production_app"), dir) == :allowed
    assert create_as(operator, @data, role("ehos_billing_production_owner"), dir) == :allowed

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
            # A second object for a kept role could be made labelled to be reclaimed, changed to
            # be dropped with it, and deleted.
            another_object:
              "ehos_billing_production_app"
              |> role()
              |> put_in(["metadata", "name"], "ehos-billing-production-other")
              |> put_in(["metadata", "labels", "ehos.empowered.house/reclaim"], "delete"),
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

  # D-171, D-149: the instance's managing role only disarmed, the change to that from the shape
  # step 2 gave it, and an application's roles taking the connections the instance keeps for them.
  # The objects are made for instances that do not exist, so CloudNativePG touches no real role.
  test "writes the managing role only disarmed, and the reserved connections' membership",
       %{operator: operator, tmp_dir: dir} do
    instance = "cluster-test-#{System.unique_integer([:positive])}"
    disarmed = Binding.sessions_role_disarmed(instance)
    armed = step_two_role(instance)

    assert create_as(operator, @data, disarmed, dir) == :allowed
    assert {:denied, @writes} = create_as(operator, @data, armed, dir)

    # As 0.24.0 to 0.28.0 wrote it, with the operator's field manager, and left it after a pass
    # stopped: the operator may change it to disarmed, and delete it only then.
    assert {_output, 0} =
             kubectl(
               ["-n", @data, "apply", "--server-side", "--field-manager", "ehos-operator"] ++
                 ["-f", write!(armed, dir)]
             )

    on_exit(fn ->
      kubectl([
        "-n",
        @data,
        "delete",
        "databaserole",
        "#{instance}-ehos-sessions",
        "--wait=false"
      ])
    end)

    assert {:denied, @writes} = delete_as(operator, armed)
    assert replace_as(operator, disarmed, dir) == :allowed
    assert {:denied, @writes} = replace_as(operator, put_in(armed, ["spec", "comment"], "x"), dir)

    # Disarmed, it is deleted, so CloudNativePG drops it; nothing arms it again.
    other = Binding.sessions_role_disarmed("#{instance}x")
    assert {_output, 0} = kubectl(["-n", @data, "create", "-f", write!(other, dir)])

    on_exit(fn ->
      kubectl([
        "-n",
        @data,
        "delete",
        "databaserole",
        "#{instance}x-ehos-sessions",
        "--wait=false"
      ])
    end)

    assert delete_as(operator, other) == :allowed
    assert {:denied, @writes} = patch_as(operator, other, %{"spec" => %{"login" => true}})

    # CloudNativePG's own validation refuses a certificate for a role that does not sign in,
    # before the policy sees it.
    assert {:error, refused} =
             create_as(operator, @data, put_in(disarmed, ["spec", "clientCertificate"], %{}), dir)

    assert refused =~ "clientCertificate requires the role to have login enabled"

    assert create_as(
             operator,
             @data,
             role("ehos_billing_production_app", %{"inRoles" => ["pg_use_reserved_connections"]}),
             dir
           ) == :allowed

    for {why, answer} <-
          [
            step_two: armed,
            another_name: put_in(disarmed, ["spec", "name"], "ehos_x_app"),
            another_object: put_in(disarmed, ["metadata", "name"], "#{instance}-other"),
            another_instance: put_in(disarmed, ["spec", "cluster", "name"], "#{instance}y"),
            login: put_in(disarmed, ["spec", "login"], true),
            createrole: put_in(disarmed, ["spec", "createrole"], true),
            superuser: put_in(disarmed, ["spec", "superuser"], true),
            createdb: put_in(disarmed, ["spec", "createdb"], true),
            replication: put_in(disarmed, ["spec", "replication"], true),
            bypassrls: put_in(disarmed, ["spec", "bypassrls"], true),
            signal: put_in(disarmed, ["spec", "inRoles"], ["pg_signal_backend"]),
            reserved: put_in(disarmed, ["spec", "inRoles"], ["pg_use_reserved_connections"]),
            a_password:
              disarmed
              |> update_in(["spec"], &Map.delete(&1, "disablePassword"))
              |> put_in(["spec", "passwordSecret"], %{"name" => "ehos-sessions-#{instance}"}),
            password_kept: update_in(disarmed, ["spec"], &Map.delete(&1, "disablePassword")),
            connections: put_in(disarmed, ["spec", "connectionLimit"], 3),
            kept_when_its_object_goes:
              put_in(disarmed, ["spec", "databaseRoleReclaimPolicy"], "retain"),
            expiring: put_in(disarmed, ["spec", "validUntil"], "2026-10-01T00:00:00Z"),
            # One CloudNativePG admits, so the policy's own clause is what refuses it.
            certificate_block:
              put_in(disarmed, ["spec", "clientCertificate"], %{"enabled" => false}),
            unlabelled: unlabelled(disarmed),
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

  # D-171: a schema's two groups, which a session's role is made a member of in a later step, only
  # without sign-in, password, certificate or membership; nothing is made a member of a group, an
  # application's role among them. CloudNativePG touches no real role: these are dry runs, and the
  # objects made for the reclaim's case name a cluster that does not exist.
  test "writes a schema's two groups only without sign-in, password or membership",
       %{operator: operator, tmp_dir: dir} do
    binding = %Binding{
      application: "billing",
      environment: "production",
      resource: @instance,
      schema: "ehos_billing_production"
    }

    read = Binding.group_role(binding, :read)
    write = Binding.group_role(binding, :write)

    assert create_as(operator, @data, read, dir) == :allowed
    assert create_as(operator, @data, write, dir) == :allowed

    for {why, answer} <-
          [
            login: put_in(read["spec"]["login"], true),
            membership: put_in(write["spec"]["inRoles"], ["ehos_billing_production_read"]),
            reserved: put_in(read["spec"]["inRoles"], ["pg_use_reserved_connections"]),
            signal: put_in(read["spec"]["inRoles"], ["pg_signal_backend"]),
            a_password:
              update_in(read["spec"], fn spec ->
                spec
                |> Map.delete("disablePassword")
                |> Map.put("passwordSecret", %{"name" => "ehos-role-ehos-billing-production-read"})
              end),
            password_kept: update_in(read["spec"], &Map.delete(&1, "disablePassword")),
            createrole: put_in(read["spec"]["createrole"], true),
            superuser: put_in(read["spec"]["superuser"], true),
            createdb: put_in(read["spec"]["createdb"], true),
            replication: put_in(read["spec"]["replication"], true),
            bypassrls: put_in(read["spec"]["bypassrls"], true),
            certificate_block: put_in(read["spec"]["clientCertificate"], %{"enabled" => false}),
            expiring: put_in(read["spec"]["validUntil"], "2026-10-01T00:00:00Z"),
            dropped_with_its_object: put_in(read["spec"]["databaseRoleReclaimPolicy"], "delete"),
            another_group: put_in(read["spec"]["name"], "ehos_billing_production_admin"),
            # A second object for a group could delete and make it again, labelled to be dropped.
            another_object:
              read
              |> put_in(["metadata", "name"], "ehos-billing-production-other")
              |> put_in(["metadata", "labels", "ehos.empowered.house/reclaim"], "delete"),
            not_ehos: put_in(read["spec"]["name"], "billing_read"),
            unlabelled: unlabelled(read),
            # An application's role is a member of no group, its own schema's or another's.
            application_in_its_group:
              role("ehos_billing_production_app", %{
                "inRoles" => ["pg_use_reserved_connections", "ehos_billing_production_write"]
              }),
            application_in_a_group:
              role("ehos_x_app", %{"inRoles" => ["ehos_billing_production_read"]})
          ]
          |> each_created_as(operator, dir) do
      assert {:denied, @writes} == answer, "a group role with #{why} was admitted"
    end

    # D-100: a group made labelled to be reclaimed is dropped with its object, as the binding's
    # roles are; one made kept is not, and the label never changes.
    {key, value} = Binding.reclaim_label()
    suffix = System.unique_integer([:positive])

    [kept, reclaimed] =
      for {schema, reclaim} <- [{"ehos_k#{suffix}_x", false}, {"ehos_r#{suffix}_x", true}] do
        manifest =
          %{binding | schema: schema, reclaim: reclaim, resource: "cluster-test-#{suffix}"}
          |> Binding.group_role(:read)

        assert {_output, 0} =
                 kubectl(["--as", operator, "-n", @data, "create", "-f", write!(manifest, dir)])

        object = manifest["metadata"]["name"]

        on_exit(fn ->
          kubectl(["-n", @data, "delete", "databaserole", object, "--wait=false"])
        end)

        manifest
      end

    dropped = %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}}

    assert patch_as(operator, reclaimed, dropped) == :allowed
    assert {:denied, @writes} = patch_as(operator, kept, dropped)

    assert {:denied, @writes} =
             patch_as(operator, kept, %{"metadata" => %{"labels" => %{key => value}}})

    assert {:denied, @writes} = patch_as(operator, reclaimed, %{"spec" => %{"login" => true}})

    assert {:denied, @writes} =
             patch_as(operator, reclaimed, %{"spec" => %{"inRoles" => ["pg_signal_backend"]}})

    assert {:denied, @writes} = delete_as(operator, kept)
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

    assert patch_as(operator, reclaimed, dropped) == :allowed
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

    assert delete_as(operator, reclaimed) == :allowed
  end

  test "writes only apps, never asks a schema dropped, and changes none it keeps",
       %{operator: operator, tmp_dir: dir} do
    assert create_as(operator, @data, database(["ehos_billing_production"]), dir) == :allowed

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

    assert replace_as(operator, added, dir) == :allowed
    assert {:denied, @writes} = replace_as(operator, changed, dir)
    assert replace_as(operator, removed, dir) == :allowed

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

  # The managing role as step 2 wrote it, from 0.24.0 to 0.28.0 (D-150).
  defp step_two_role(instance) do
    instance
    |> Binding.sessions_role_disarmed()
    |> Map.put("spec", %{
      "cluster" => %{"name" => instance},
      "name" => "ehos_sessions",
      "comment" => "EHOS: makes and drops people's database sessions' roles, through OpenBao",
      "login" => true,
      "createrole" => true,
      "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"],
      "connectionLimit" => 3,
      "databaseRoleReclaimPolicy" => "retain",
      "passwordSecret" => %{"name" => "ehos-sessions-#{instance}"}
    })
  end

  defp schemas(names), do: for(name <- names, do: %{"name" => name, "owner" => name <> "_owner"})

  defp labels, do: %{"app.kubernetes.io/managed-by" => "ehos-operator"}

  defp unlabelled(manifest), do: put_in(manifest, ["metadata", "labels"], %{})
end

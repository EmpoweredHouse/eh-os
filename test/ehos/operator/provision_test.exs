defmodule Ehos.Operator.ProvisionTest do
  # D-170: a binding's roles and schema on a database outside the installation, made as its
  # managing role against the test database's PostgreSQL, inside the sandbox's transaction, so the
  # roles it makes are rolled back with it. Roles are the server's, so each test names its own.
  use Ehos.DataCase, async: true

  import ExUnit.CaptureIO
  import Hammox

  alias Ehos.Operator.{Binding, Provision}

  @moduletag evidence: "D-170"

  doctest Provision

  # A CA's certificate in PEM: a CA with none fails before any connection.
  @ca_pem :public_key.pem_encode([
            {:Certificate,
             :public_key.pkix_test_root_cert("resource-ca", key: {:namedCurve, :secp256r1}).cert,
             :not_encrypted}
          ])

  setup do
    suffix = System.unique_integer([:positive])
    managing = "provision_managing_#{suffix}"
    administrator = "provision_dba_#{suffix}"
    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("GRANT CREATE ON DATABASE #{database()} TO #{managing}")
    # D-189: the administrator's preparation, so the Job grants CONNECT to what it makes.
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{managing} WITH GRANT OPTION")
    Repo.query!("CREATE ROLE #{administrator} NOLOGIN")
    application = "ledger#{suffix}"

    request = %{
      binding: %Binding{
        application: application,
        environment: "stand-in",
        resource: "external",
        schema: "ehos_#{application}_stand_in"
      },
      passwords: %{owner: password(), app: password()},
      limits: %{owner: 5, app: 20},
      administrator: administrator
    }

    %{managing: managing, administrator: administrator, request: request}
  end

  defp database, do: Repo.query!("SELECT current_database()").rows |> hd() |> hd()

  defp password, do: Binding.new_password()

  # Provisions as `role`, keeping each statement, then hands the connection back to the test's own
  # role.
  defp provisioned(role, request) do
    Repo.query!("SET LOCAL ROLE #{role}")
    test = self()

    result =
      Provision.provisioned(
        fn sql, params ->
          send(test, {:statement, sql})
          Repo.query!(sql, params).rows
        end,
        request
      )

    Repo.query!("RESET ROLE")
    result
  end

  defp statements do
    receive do
      {:statement, sql} -> [sql | statements()]
    after
      0 -> []
    end
  end

  defp role(name) do
    Repo.query!(
      "SELECT rolcanlogin, rolconnlimit, rolsuper, rolcreaterole, rolcreatedb, rolinherit, " <>
        "shobj_description(oid, 'pg_authid') FROM pg_roles WHERE rolname = $1",
      [name]
    ).rows
  end

  defp connect?(role),
    do:
      Repo.query!("SELECT has_database_privilege($1, current_database(), 'CONNECT')", [role]).rows ==
        [[true]]

  defp members(group) do
    Repo.query!(
      "SELECT m.rolname, a.admin_option, a.inherit_option, a.set_option " <>
        "FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid " <>
        "JOIN pg_roles m ON m.oid = a.member WHERE g.rolname = $1 ORDER BY m.rolname",
      [group]
    ).rows
  end

  defp schema_owner(schema) do
    Repo.query!(
      "SELECT pg_get_userbyid(nspowner)::text FROM pg_namespace WHERE nspname = $1",
      [schema]
    ).rows
  end

  test "makes the two roles, the two groups and the schema, each marked as the binding's",
       %{managing: managing, request: %{binding: binding} = request} do
    assert %{"provisioned" => true, "reason" => "Provisioned"} = provisioned(managing, request)

    owner = Binding.role_name(binding, :owner)
    app = Binding.role_name(binding, :app)

    assert role(owner) == [[true, 5, false, false, false, true, Binding.comment(binding, :owner)]]
    assert role(app) == [[true, 20, false, false, false, true, Binding.comment(binding, :app)]]

    for group <- Binding.groups() do
      assert [[false, -1, false, false, false, true, comment]] =
               role(Binding.role_name(binding, group))

      assert comment == Binding.comment(binding, group)
    end

    assert schema_owner(binding.schema) == [[owner]]
  end

  # D-189: with PUBLIC holding no CONNECT, each role connects through a grant of its own, and a
  # person's role through the group it is a member of.
  test "grants CONNECT on the database to the two roles and the two groups", %{
    managing: managing,
    request: %{binding: binding} = request
  } do
    Repo.query!(~s|REVOKE CONNECT ON DATABASE "#{database()}" FROM PUBLIC|)
    assert %{"provisioned" => true} = provisioned(managing, request)

    for role <- [:owner, :app, :read, :write],
        do: assert(connect?(Binding.role_name(binding, role)), inspect(role))

    person = "provision_person_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{person} NOLOGIN")
    refute connect?(person)
    Repo.query!("GRANT #{Binding.role_name(binding, :read)} TO #{person} WITH INHERIT TRUE")
    assert connect?(person)
  end

  # D-189: a GRANT without the grant option only warns; PUBLIC's CONNECT would hide it.
  test "refuses a managing role that may not grant CONNECT, and makes nothing", %{
    request: %{binding: binding} = request
  } do
    managing = "provision_nogrant_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("GRANT CREATE ON DATABASE #{database()} TO #{managing}")

    assert provisioned(managing, request) == %{
             "provisioned" => false,
             "reason" => "ManagingRoleRefused",
             "message" =>
               "The managing role may not grant CONNECT on the database. As the owner of the " <>
                 "database, run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION."
           }

    assert role(Binding.role_name(binding, :owner)) == []
  end

  test "leaves the managing role ADMIN OPTION on what it made, and no right to act as any",
       %{managing: managing, request: %{binding: binding} = request} do
    provisioned(managing, request)

    for role <- [:owner, :app | Binding.groups()] do
      assert [managing, true, false, false] in members(Binding.role_name(binding, role))
    end

    refute Repo.query!(
             "SELECT pg_has_role($1, $2, 'USAGE') OR pg_has_role($1, $2, 'SET')",
             [managing, Binding.role_name(binding, :owner)]
           ).rows == [[true]]
  end

  test "grants each group to the administrator's role, to grant on and not to read",
       %{managing: managing, administrator: administrator, request: %{binding: binding} = request} do
    provisioned(managing, request)

    for group <- Binding.groups() do
      assert [administrator, true, false, false] in members(Binding.role_name(binding, group))
    end

    Repo.query!("CREATE TABLE #{binding.schema}.t (id int)")
    Repo.query!("GRANT USAGE ON SCHEMA #{binding.schema} TO #{binding.schema}_read")
    Repo.query!("GRANT SELECT ON #{binding.schema}.t TO #{binding.schema}_read")

    refute privilege?(administrator, "#{binding.schema}.t")

    # A person's role, granted the group by the administrator as themselves, reads through it,
    # also when it is NOINHERIT.
    Repo.query!("CREATE ROLE #{binding.schema}_person NOLOGIN NOINHERIT")
    Repo.query!("SET LOCAL ROLE #{administrator}")

    Repo.query!(
      "GRANT #{binding.schema}_read TO #{binding.schema}_person WITH INHERIT TRUE, SET FALSE"
    )

    Repo.query!("RESET ROLE")

    assert privilege?("#{binding.schema}_person", "#{binding.schema}.t")
  end

  test "names no password in clear in any statement",
       %{managing: managing, request: request} do
    provisioned(managing, request)
    sent = Enum.join(statements(), "\n")

    refute sent =~ request.passwords.owner
    refute sent =~ request.passwords.app
    assert sent =~ "PASSWORD 'SCRAM-SHA-256$4096:"
  end

  test "runs again on what it made, with new passwords, and changes nothing else",
       %{managing: managing, request: %{binding: binding} = request} do
    provisioned(managing, request)
    statements()

    again = %{
      request
      | passwords: %{owner: password(), app: password()},
        limits: %{owner: 6, app: 21}
    }

    assert %{"provisioned" => true} = provisioned(managing, again)
    refute Enum.any?(statements(), &(&1 =~ ~r/\A(CREATE|COMMENT)/))
    assert [[true, 6 | _rest]] = role(Binding.role_name(binding, :owner))
    assert schema_owner(binding.schema) == [[Binding.role_name(binding, :owner)]]
  end

  # #1708: the data was dropped and the roles kept, and the database's administrator changed. The
  # former administrator, and the person it gave a group to, reach nothing the new schema holds.
  test "a schema made again over kept groups leaves none of a former administrator's grants",
       %{managing: managing, administrator: former, request: %{binding: binding} = request} do
    provisioned(managing, request)
    read = Binding.role_name(binding, :read)
    person = "#{binding.schema}_person"
    Repo.query!("CREATE ROLE #{person} NOLOGIN")
    Repo.query!("SET LOCAL ROLE #{former}")
    Repo.query!("GRANT #{read} TO #{person} WITH INHERIT TRUE, SET FALSE")
    Repo.query!("RESET ROLE")
    Repo.query!("DROP SCHEMA #{binding.schema}")

    administrator = "provision_dba_now_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{administrator} NOLOGIN")

    assert %{"provisioned" => true} =
             provisioned(managing, %{request | administrator: administrator})

    for group <- Binding.groups() do
      assert members(Binding.role_name(binding, group)) ==
               Enum.sort([[administrator, true, false, false], [managing, true, false, false]])
    end
  end

  # The administrator stays, and the people it gave a group to for the dropped data lose it.
  test "a schema made again over kept groups leaves none of the same administrator's grants",
       %{managing: managing, administrator: administrator, request: %{binding: binding} = request} do
    provisioned(managing, request)
    read = Binding.role_name(binding, :read)
    person = "#{binding.schema}_person"
    Repo.query!("CREATE ROLE #{person} NOLOGIN")
    Repo.query!("SET LOCAL ROLE #{administrator}")
    Repo.query!("GRANT #{read} TO #{person} WITH INHERIT TRUE, SET FALSE")
    Repo.query!("RESET ROLE")
    Repo.query!("DROP SCHEMA #{binding.schema}")

    assert %{"provisioned" => true} = provisioned(managing, request)

    for group <- Binding.groups() do
      assert members(Binding.role_name(binding, group)) ==
               Enum.sort([[administrator, true, false, false], [managing, true, false, false]])
    end
  end

  test "a schema there keeps the grants of its groups when it runs again",
       %{managing: managing, administrator: administrator, request: %{binding: binding} = request} do
    provisioned(managing, request)
    read = Binding.role_name(binding, :read)
    person = "#{binding.schema}_person"
    Repo.query!("CREATE ROLE #{person} NOLOGIN")
    Repo.query!("SET LOCAL ROLE #{administrator}")
    Repo.query!("GRANT #{read} TO #{person} WITH INHERIT TRUE, SET FALSE")
    Repo.query!("RESET ROLE")

    assert %{"provisioned" => true} = provisioned(managing, request)
    assert [person, false, true, false] in members(read)
  end

  test "refuses a role of the binding's names that it did not make for this binding",
       %{managing: managing, request: %{binding: binding} = request} do
    app = Binding.role_name(binding, :app)
    Repo.query!("CREATE ROLE #{app} NOLOGIN")

    assert provisioned(managing, request) == %{
             "provisioned" => false,
             "reason" => "RoleTaken",
             "message" =>
               "The role #{app} is there and is not one EHOS made for #{binding.application} " <>
                 "in stand-in. The administrator of the database renames or drops it."
           }

    assert role(Binding.role_name(binding, :owner)) == []
  end

  test "refuses a role another binding of the same schema's name made",
       %{managing: managing, request: %{binding: binding} = request} do
    provisioned(managing, request)

    # `a` in `b-c` and `a-b` in `c` share the schema ehos_a_b_c.
    other = %{binding | application: binding.application <> "-stand", environment: "in"}

    assert %{"provisioned" => false, "reason" => "RoleTaken"} =
             provisioned(managing, %{request | binding: other})
  end

  # Another role that may make roles on the server makes one of the binding's names, copies its
  # comment and grants it to the managing role WITH ADMIN: it would keep its own ADMIN OPTION, and
  # so reach the schema EHOS made with it.
  test "refuses a role another made and granted to the managing role, its comment copied",
       %{managing: managing, request: %{binding: binding} = request} do
    forger = "provision_forger_#{System.unique_integer([:positive])}"
    owner = Binding.role_name(binding, :owner)
    Repo.query!("CREATE ROLE #{forger} NOLOGIN CREATEROLE")
    Repo.query!("SET LOCAL ROLE #{forger}")
    Repo.query!("CREATE ROLE #{owner} NOLOGIN")
    Repo.query!("COMMENT ON ROLE #{owner} IS '#{Binding.comment(binding, :owner)}'")
    Repo.query!("GRANT #{owner} TO #{managing} WITH ADMIN TRUE")
    Repo.query!("RESET ROLE")

    assert %{"provisioned" => false, "reason" => "RoleTaken"} = provisioned(managing, request)
    assert schema_owner(binding.schema) == []
  end

  test "refuses a schema another role owns, and changes nothing",
       %{managing: managing, administrator: administrator, request: %{binding: binding} = request} do
    owner = Binding.role_name(binding, :owner)
    Repo.query!("CREATE ROLE #{owner} NOLOGIN")
    Repo.query!("COMMENT ON ROLE #{owner} IS '#{Binding.comment(binding, :owner)}'")
    Repo.query!("GRANT #{owner} TO #{managing} WITH ADMIN TRUE")
    Repo.query!("CREATE SCHEMA #{binding.schema} AUTHORIZATION #{administrator}")

    assert provisioned(managing, request) == %{
             "provisioned" => false,
             "reason" => "SchemaTaken",
             "message" =>
               "The schema #{binding.schema} is owned by another role. The administrator of " <>
                 "the database moves it, or gives it to #{binding.schema}_owner."
           }

    assert role(Binding.role_name(binding, :app)) == []
  end

  test "refuses a schema whose roles are gone",
       %{managing: managing, administrator: administrator, request: %{binding: binding} = request} do
    Repo.query!("CREATE SCHEMA #{binding.schema} AUTHORIZATION #{administrator}")

    assert %{"provisioned" => false, "reason" => "SchemaLeft"} = provisioned(managing, request)
  end

  test "a managing role that may not create roles is refused, and is left no membership",
       %{request: request} do
    plain = "provision_plain_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{plain} NOLOGIN")
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{plain} WITH GRANT OPTION")
    error = assert_raise Postgrex.Error, fn -> provisioned(plain, request) end
    Repo.query!("RESET ROLE")

    assert Provision.statement_refused(error, "provisioning")["reason"] == "ManagingRoleRefused"
    refute Provision.statement_refused(error, "provisioning")["message"] =~ "CREATE ROLE"
    assert role(Binding.role_name(request.binding, :owner)) == []
  end

  test "a provisioning that fails after it took SET on the owner role leaves no membership",
       %{request: %{binding: binding} = request} do
    # A managing role that may make roles but not schemas: CREATE SCHEMA fails after the grant.
    managing = "provision_noschema_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{managing} WITH GRANT OPTION")

    # As the Job's own transaction, which a refused statement rolls back whole.
    assert {:error, %Postgrex.Error{postgres: %{code: :insufficient_privilege}}} =
             Repo.transaction(fn ->
               try do
                 provisioned(managing, request)
               rescue
                 error in Postgrex.Error -> Repo.rollback(error)
               end
             end)

    Repo.query!("RESET ROLE")

    assert Repo.query!(
             "SELECT FROM pg_auth_members a JOIN pg_roles m ON m.oid = a.member WHERE m.rolname = $1",
             [managing]
           ).rows == []

    assert role(Binding.role_name(binding, :owner)) == []
  end

  test "quotes the administrator's role, which may hold characters a name needs quotes for",
       %{managing: managing, request: %{binding: binding} = request} do
    administrator = "dba.#{System.unique_integer([:positive])}@example.com"
    Repo.query!(~s|CREATE ROLE "#{administrator}" NOLOGIN|)

    assert %{"provisioned" => true} =
             provisioned(managing, %{request | administrator: administrator})

    assert [administrator, true, false, false] in members(Binding.role_name(binding, :read))
  end

  test "without an administrator's role, grants no group to anyone",
       %{managing: managing, request: %{binding: binding} = request} do
    provisioned(managing, %{request | administrator: nil})

    assert members(Binding.role_name(binding, :write)) == [[managing, true, false, false]]
  end

  describe "the request" do
    test "takes the binding and what it is given from the Job's variables" do
      owner = password()
      app = password()

      assert %{
               binding: %Binding{schema: "ehos_ledger_stand_in", application: "ledger"},
               passwords: %{owner: ^owner, app: ^app},
               limits: %{owner: 5, app: 20},
               administrator: nil,
               checked: %{ca_digest: digest, role: role}
             } = Provision.request(variables(owner, app))

      assert digest == digest(@ca_pem)
      assert role == Repo.config()[:username]
    end

    # #1720: what the pass of the resource's check signed in with, which it holds itself to.
    test "refuses a digest that is not a SHA-256, or no role, naming only the variable" do
      variables = variables(password(), password())

      assert_raise ArgumentError, "EHOS_CHECKED_CA_DIGEST is not one EHOS sets", fn ->
        Provision.request(%{variables | "EHOS_CHECKED_CA_DIGEST" => "C0FFEE"})
      end

      assert_raise ArgumentError, "EHOS_CHECKED_ROLE is not one EHOS sets", fn ->
        Provision.request(%{variables | "EHOS_CHECKED_ROLE" => ""})
      end

      assert_raise ArgumentError, "the job's environment lacks EHOS_CHECKED_ROLE", fn ->
        Provision.request(Map.delete(variables, "EHOS_CHECKED_ROLE"))
      end
    end

    test "refuses a variable EHOS does not set, naming only the variable" do
      error =
        assert_raise ArgumentError, fn ->
          Provision.request(%{variables(password(), password()) | "EHOS_OWNER_PASSWORD" => "x'"})
        end

      assert Exception.message(error) == "EHOS_OWNER_PASSWORD is not one EHOS sets"

      assert_raise ArgumentError,
                   "EHOS_APPLICATION and EHOS_ENVIRONMENT name too long a schema",
                   fn ->
                     Provision.request(%{
                       variables(password(), password())
                       | "EHOS_APPLICATION" => String.duplicate("a", 40),
                         "EHOS_ENVIRONMENT" => String.duplicate("b", 20)
                     })
                   end

      assert_raise ArgumentError, "EHOS_APPLICATION is not one EHOS sets", fn ->
        Provision.request(%{variables(password(), password()) | "EHOS_APPLICATION" => "Ledger"})
      end
    end

    # D-170: each present only when set, and then only with the one value that sets it.
    test "takes the drop mark and the data ready from their variables" do
      variables =
        Map.merge(variables(password(), password()), %{
          "EHOS_RECLAIM" => "delete",
          "EHOS_DATA_READY" => "true"
        })

      assert %{binding: %Binding{reclaim: true, data_ready: true}} = Provision.request(variables)

      assert %{binding: %Binding{reclaim: false, data_ready: false}} =
               Provision.request(variables(password(), password()))

      assert_raise ArgumentError, "EHOS_DATA_READY is not one EHOS sets", fn ->
        Provision.request(%{variables | "EHOS_DATA_READY" => "yes"})
      end
    end

    test "takes a removal's binding from its names alone" do
      env = Map.take(variables(password(), password()), ["EHOS_APPLICATION", "EHOS_ENVIRONMENT"])

      assert Provision.removal(env) == %{
               binding: %Binding{
                 application: "ledger",
                 environment: "stand-in",
                 resource: "external",
                 schema: "ehos_ledger_stand_in"
               }
             }
    end
  end

  describe "a run of the Job" do
    setup :verify_on_exit!

    @tag :tmp_dir
    test "prints that nothing answers at a closed port", %{tmp_dir: dir} do
      config = Repo.config()
      ca = Path.join(dir, "ca.crt")
      File.write!(ca, @ca_pem)

      variables =
        Map.merge(variables(password(), password()), %{
          "PGHOST" => config[:hostname],
          "PGPORT" => "1",
          "PGDATABASE" => config[:database],
          "PGUSER" => config[:username],
          "PGPASSWORD" => config[:password],
          "PGSSLROOTCERT" => ca
        })

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)
      line = String.trim(capture_io(&Provision.run/0))

      assert %{"provisioned" => false, "reason" => "DatabaseUnreachable"} =
               line |> String.replace_prefix(Provision.marker(), "") |> Jason.decode!()
    end

    @tag :tmp_dir
    test "prints that a server without TLS cannot be provisioned", %{tmp_dir: dir} do
      config = Repo.config()
      ca = Path.join(dir, "ca.crt")
      File.write!(ca, @ca_pem)

      variables =
        Map.merge(variables(password(), password()), %{
          "PGHOST" => config[:hostname],
          "PGPORT" => to_string(config[:port] || 5432),
          "PGDATABASE" => config[:database],
          "PGUSER" => config[:username],
          "PGPASSWORD" => config[:password],
          "PGSSLROOTCERT" => ca
        })

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)

      line = String.trim(capture_io(&Provision.run/0))
      assert String.starts_with?(line, Provision.marker())

      assert line |> String.replace_prefix(Provision.marker(), "") |> Jason.decode!() == %{
               "provisioned" => false,
               "reason" => "CertificateNotVerified",
               "message" => "The server does not offer TLS. Turn on TLS on the server."
             }
    end
  end

  # D-240: the Job, pointed at the impostor of Ehos.FakePostgres, which holds a certificate from
  # the entry's ca that the check signed in with. At require it sends no password and provisions
  # nothing; at the entry's prefer the impostor gets the password, so the refusal comes from
  # PGCHANNELBINDING.
  describe "a run of the Job against an impostor database" do
    setup :verify_on_exit!

    @describetag :tmp_dir
    @describetag :capture_log
    @describetag evidence: "D-240"

    test "sends no password at require, and says why the managing role is refused", %{
      tmp_dir: dir
    } do
      server = Ehos.FakePostgres.start!(:cleartext)

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn ->
        impostor(server, dir, "require")
      end)

      assert %{"provisioned" => false, "reason" => "ManagingRoleRefused", "message" => message} =
               ran()

      assert message =~ "set the entry's channelBinding to prefer"
      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), :terminate]
    end

    test "sends no password when PGCHANNELBINDING is not set", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:scram)
      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> impostor(server, dir, nil) end)

      assert %{"provisioned" => false, "reason" => "ManagingRoleRefused"} = ran()
      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), :terminate]
    end

    test "sends the password at the entry's prefer", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn ->
        impostor(server, dir, "prefer")
      end)

      # The impostor closes once it has the password: the sign-in ended, not the certificate.
      assert ran() == %{
               "provisioned" => false,
               "reason" => "ManagingRoleRefused",
               "message" =>
                 "The server closed the connection during the sign-in: ssl recv (idle): " <>
                   "closed. Read the server's log for why it ended the sign-in."
             }

      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), {:password, "the-managing-password"}]
    end
  end

  # The Job's variables, as Ehos.Operator.ProvisionJob sets them, for the impostor at `server`,
  # with the impostor's CA as the one the check signed in with.
  defp impostor(server, dir, channel_binding) do
    pem = :public_key.pem_encode(Enum.map(server.cacerts, &{:Certificate, &1, :not_encrypted}))
    ca = Path.join(dir, "impostor-ca.crt")
    File.write!(ca, pem)

    password()
    |> variables(password())
    |> Map.merge(%{
      "PGHOST" => "localhost",
      "PGPORT" => Integer.to_string(server.port),
      "PGDATABASE" => "ehos",
      "PGUSER" => "ehos_manager",
      "PGPASSWORD" => "the-managing-password",
      "PGSSLROOTCERT" => ca,
      "EHOS_CHECKED_CA_DIGEST" => digest(pem),
      "EHOS_CHECKED_ROLE" => "ehos_manager"
    })
    |> with_channel_binding(channel_binding)
  end

  defp with_channel_binding(env, nil), do: env
  defp with_channel_binding(env, value), do: Map.put(env, "PGCHANNELBINDING", value)

  defp impostor_startup do
    {:startup,
     %{
       "user" => "ehos_manager",
       "database" => "ehos",
       "application_name" => "ehos-provision",
       "statement_timeout" => "20000"
     }}
  end

  # #1720: a CA changed by an upgrade before the object's check, or another role in the same
  # Secret, is not used before a check has seen it.
  describe "a run of the Job given what the check signed in with" do
    setup :verify_on_exit!

    @tag :tmp_dir
    test "refuses a CA the check did not verify the server against, before it connects",
         %{tmp_dir: dir} do
      ca = Path.join(dir, "ca.crt")
      File.write!(ca, "-----BEGIN CERTIFICATE-----\nanother\n")

      variables =
        Map.merge(variables(password(), password()), %{
          # Nothing answers here: a Job that connected would say so.
          "PGHOST" => "127.0.0.1",
          "PGPORT" => "1",
          "PGDATABASE" => "apps",
          "PGUSER" => Repo.config()[:username],
          "PGPASSWORD" => "unused",
          "PGSSLROOTCERT" => ca
        })

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)

      assert ran() == %{
               "provisioned" => false,
               "reason" => "ResourceNotChecked",
               "message" =>
                 "The entry's ca is not the one the database's check verified the server " <>
                   "against. The deployment waits for the check of the ca as it is now."
             }
    end

    @tag :tmp_dir
    test "refuses a managing role the check did not sign in as, before it connects",
         %{tmp_dir: dir} do
      ca = Path.join(dir, "ca.crt")
      File.write!(ca, @ca_pem)

      variables =
        Map.merge(variables(password(), password()), %{
          "PGHOST" => "127.0.0.1",
          "PGPORT" => "1",
          "PGDATABASE" => "apps",
          "PGUSER" => "another_managing_role",
          "PGPASSWORD" => "unused",
          "PGSSLROOTCERT" => ca
        })

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)

      assert %{"provisioned" => false, "reason" => "ResourceNotChecked", "message" => message} =
               ran()

      assert message ==
               "The managingRoleSecret names another role than the one the database's check " <>
                 "signed in as. The deployment waits for the next check, within the hour."
    end
  end

  defp ran do
    capture_io(&Provision.run/0)
    |> String.trim()
    |> String.replace_prefix(Provision.marker(), "")
    |> Jason.decode!()
  end

  describe "a run of the Job asked to remove" do
    setup :verify_on_exit!

    @tag :tmp_dir
    test "prints that nothing answers at a closed port, as a removal", %{tmp_dir: dir} do
      config = Repo.config()
      ca = Path.join(dir, "ca.crt")
      File.write!(ca, @ca_pem)

      variables =
        variables(password(), password())
        |> Map.drop(["EHOS_OWNER_PASSWORD", "EHOS_RUNTIME_PASSWORD"])
        |> Map.merge(%{
          "PGHOST" => config[:hostname],
          "PGPORT" => "1",
          "PGDATABASE" => config[:database],
          "PGUSER" => config[:username],
          "PGPASSWORD" => config[:password],
          "PGSSLROOTCERT" => ca,
          "EHOS_ACTION" => "remove"
        })

      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)
      line = String.trim(capture_io(&Provision.run/0))

      assert %{"removed" => false, "reason" => "DatabaseUnreachable"} =
               result = line |> String.replace_prefix(Provision.marker(), "") |> Jason.decode!()

      refute Map.has_key?(result, "provisioned")
    end

    test "refuses an action EHOS does not ask" do
      expect(Ehos.Operator.JobEnvironmentMock, :variables, fn ->
        Map.put(variables(password(), password()), "EHOS_ACTION", "drop")
      end)

      assert_raise ArgumentError, "EHOS_ACTION is not one EHOS sets", &Provision.run/0
    end
  end

  describe "a refused statement" do
    test "says another refusal than a privilege's as a failed provisioning, without the statement" do
      error = %Postgrex.Error{
        postgres: %{code: :duplicate_object, message: "role exists"},
        query: "CREATE ROLE x PASSWORD 'SCRAM-SHA-256$4096:...'"
      }

      assert Provision.statement_refused(error, "provisioning") == %{
               "provisioned" => false,
               "reason" => "ProvisioningFailed",
               "message" =>
                 "The server refused a statement: role exists. The provisioning Job's log says which."
             }

      assert Provision.statement_refused(%Postgrex.Error{message: "closed"}, "provisioning")[
               "message"
             ] ==
               "The connection failed during the provisioning."
    end
  end

  describe "the verifier" do
    # Outside the sandbox: a role signs in only once it is committed.
    test "is one PostgreSQL takes, and signs the role in with its password" do
      config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
      {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
      name = "provision_verifier_#{System.unique_integer([:positive])}"
      secret = password()

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
        Postgrex.query!(admin, "DROP ROLE IF EXISTS #{name}", [])
      end)

      Postgrex.query!(
        admin,
        "CREATE ROLE #{name} LOGIN PASSWORD '#{Provision.verifier(secret)}'",
        []
      )

      {:ok, conn} =
        Postgrex.start_link(
          Keyword.merge(config,
            username: name,
            password: secret,
            pool_size: 1,
            backoff_type: :stop
          )
        )

      assert %{rows: [[^name]]} = Postgrex.query!(conn, "SELECT current_user::text", [])
    end
  end

  defp variables(owner, app) do
    %{
      "EHOS_APPLICATION" => "ledger",
      "EHOS_ENVIRONMENT" => "stand-in",
      "EHOS_OWNER_PASSWORD" => owner,
      "EHOS_RUNTIME_PASSWORD" => app,
      "EHOS_OWNER_CONNECTION_LIMIT" => "5",
      "EHOS_RUNTIME_CONNECTION_LIMIT" => "20",
      # What a check signed in with: the CA the runs below mount, and the test's role.
      "EHOS_CHECKED_CA_DIGEST" => digest(@ca_pem),
      "EHOS_CHECKED_ROLE" => Repo.config()[:username]
    }
  end

  defp digest(ca), do: :sha256 |> :crypto.hash(ca) |> Base.encode16(case: :lower)

  defp privilege?(role, table),
    do:
      Repo.query!("SELECT has_table_privilege($1, $2, 'SELECT')", [role, table]).rows == [[true]]
end

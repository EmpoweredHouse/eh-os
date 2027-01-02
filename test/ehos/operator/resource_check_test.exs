defmodule Ehos.Operator.ResourceCheckTest do
  # D-170: the check of a database outside the installation, run as its managing role against the
  # test database's PostgreSQL, inside the sandbox's transaction, so the roles it makes and the
  # privileges it takes from PUBLIC are rolled back with it. Not async: taking CONNECT from PUBLIC
  # on every database locks their rows in pg_database until the test ends.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureIO
  import Hammox

  alias Ehos.Operator.{ResourceCheck, ResourceCheckJob}

  @moduletag evidence: "D-170"

  doctest ResourceCheck

  setup do
    # #2380: two test runs on one server (each MIX_TEST_PARTITION is a database, not a server)
    # would each hold their own database's row in pg_database from the GRANT below, then wait for
    # the other's in prepared/0: a deadlock. pg_database is shared by every database of the
    # server, so this lock makes the second run wait before it takes any row, until the
    # sandbox's transaction ends. An advisory lock would not: its key is per database. The mode
    # conflicts with itself, with VACUUM and ANALYZE of pg_database and with stronger modes, but
    # not with the ROW EXCLUSIVE that CREATE DATABASE and a grant on a database take.
    Repo.query!("LOCK TABLE pg_database IN SHARE UPDATE EXCLUSIVE MODE")

    suffix = System.unique_integer([:positive])
    managing = "check_managing_#{suffix}"
    administrator = "check_dba_#{suffix}"
    [[number]] = Repo.query!("SELECT current_setting('server_version_num')::int").rows

    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    # D-189: the administrator's preparation, so the managing role may grant CONNECT.
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{managing} WITH GRANT OPTION")
    Repo.query!("CREATE ROLE #{administrator} NOLOGIN")

    %{
      managing: managing,
      administrator: administrator,
      schema: "ehos_check_#{suffix}",
      version: div(number, 10_000)
    }
  end

  # What an administrator's preparation takes from PUBLIC (D-170): CONNECT on every database, this
  # one included (D-189).
  defp prepared do
    Repo.query!("REVOKE TEMPORARY, CREATE ON DATABASE #{database()} FROM PUBLIC")

    for [name] <- Repo.query!("SELECT datname FROM pg_database WHERE datallowconn").rows,
        do: Repo.query!(~s|REVOKE CONNECT ON DATABASE "#{name}" FROM PUBLIC|)
  end

  defp database, do: Repo.query!("SELECT current_database()").rows |> hd() |> hd()

  # The schema and its two groups, made as the managing role makes them, which so holds ADMIN on
  # each.
  defp groups(%{managing: managing, schema: schema}) do
    Repo.query!("CREATE ROLE #{schema}_owner NOLOGIN")
    Repo.query!("CREATE SCHEMA IF NOT EXISTS #{schema} AUTHORIZATION #{schema}_owner")
    Repo.query!("SET LOCAL ROLE #{managing}")
    Repo.query!("SET LOCAL createrole_self_grant = ''")
    Repo.query!("CREATE ROLE #{schema}_read NOLOGIN")
    Repo.query!("CREATE ROLE #{schema}_write NOLOGIN")
    Repo.query!("RESET ROLE")
  end

  # Runs the check as `role`, then hands the connection back to the test's own role.
  defp checked(role, version, administrator) do
    Repo.query!("SET LOCAL ROLE #{role}")

    result =
      ResourceCheck.checked(
        fn sql, params -> Repo.query!(sql, params).rows end,
        version,
        administrator,
        []
      )

    Repo.query!("RESET ROLE")
    result
  end

  defp lines(result), do: Map.new(result["checks"], &{&1["name"], &1["passed"]})

  test "a managing role prepared as D-170 and D-189 say is fit, and the administrator gets each group",
       %{managing: managing, administrator: administrator, schema: schema, version: version} =
         context do
    prepared()
    groups(context)
    Repo.query!("CREATE ROLE #{schema}_person NOLOGIN")
    Repo.query!("GRANT #{schema}_read TO #{schema}_person WITH INHERIT TRUE, SET FALSE")

    result = checked(managing, version, administrator)

    assert lines(result) == %{
             "version" => true,
             "superuser" => true,
             "createDatabase" => true,
             "createRole" => true,
             "replication" => true,
             "bypassRls" => true,
             "grantConnect" => true,
             "memberships" => true,
             "publicDatabase" => true,
             "publicConnect" => true,
             "administratorRole" => true
           }

    assert ResourceCheck.fit?(result)

    assert result["groups"] == [
             %{
               "name" => "#{schema}_read",
               "members" => 2,
               "listed" => [
                 %{"role" => administrator, "admin" => true, "inherit" => false, "set" => false},
                 %{
                   "role" => "#{schema}_person",
                   "admin" => false,
                   "inherit" => true,
                   "set" => false
                 }
               ]
             },
             %{
               "name" => "#{schema}_write",
               "members" => 1,
               "listed" => [
                 %{"role" => administrator, "admin" => true, "inherit" => false, "set" => false}
               ]
             }
           ]

    assert result["groupsOmitted"] == 0
  end

  test "the administrator's grant gives it no read, and it can grant the group as itself",
       %{managing: managing, administrator: administrator, schema: schema, version: version} =
         context do
    prepared()
    groups(context)
    Repo.query!("CREATE TABLE #{schema}.t (id int)")
    Repo.query!("GRANT USAGE ON SCHEMA #{schema} TO #{schema}_read")
    Repo.query!("GRANT SELECT ON #{schema}.t TO #{schema}_read")

    checked(managing, version, administrator)

    refute privilege?("SELECT has_table_privilege('#{administrator}', '#{schema}.t', 'SELECT')")

    Repo.query!("CREATE ROLE #{schema}_reader NOLOGIN NOINHERIT")
    Repo.query!("SET LOCAL ROLE #{administrator}")
    Repo.query!("GRANT #{schema}_read TO #{schema}_reader WITH INHERIT TRUE, SET FALSE")
    Repo.query!("RESET ROLE")

    assert privilege?("SELECT has_table_privilege('#{schema}_reader', '#{schema}.t', 'SELECT')")
  end

  test "a group made before the administrator was named gets its grant at the next check",
       %{managing: managing, administrator: administrator, version: version} = context do
    prepared()
    groups(context)

    without = checked(managing, version, nil)
    assert Enum.all?(without["groups"], &(&1["listed"] == []))

    checked(managing, version, administrator)
    # The hour after: the grant is there, and granting it again changes nothing.
    with_administrator = checked(managing, version, administrator)

    assert Enum.all?(
             with_administrator["groups"],
             &(&1["listed"] ==
                 [%{"role" => administrator, "admin" => true, "inherit" => false, "set" => false}])
           )
  end

  # D-187: a role taken out of administratorRole loses each group, and what it granted with it.
  describe "a former administrator's role" do
    setup %{managing: managing, administrator: administrator, version: version} = context do
      prepared()
      groups(context)
      checked(managing, version, administrator)

      # A person's role, granted the read group by the administrator as themselves.
      person = "check_person_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{person} NOLOGIN")
      Repo.query!("SET LOCAL ROLE #{administrator}")
      Repo.query!("GRANT #{context.schema}_read TO #{person} WITH INHERIT TRUE, SET FALSE")
      Repo.query!("RESET ROLE")

      %{person: person}
    end

    defp members(group) do
      Repo.query!(
        "SELECT m.rolname FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid " <>
          "JOIN pg_roles m ON m.oid = a.member WHERE g.rolname = $1 ORDER BY 1",
        [group]
      ).rows
      |> List.flatten()
    end

    test "loses each group, with what it granted, when another is named",
         %{managing: managing, administrator: former, version: version, schema: schema} do
      named = "check_dba_next_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{named} NOLOGIN")

      checked(managing, version, named)

      assert members("#{schema}_read") == Enum.sort([managing, named])
      assert members("#{schema}_write") == Enum.sort([managing, named])
      refute former in members("#{schema}_write")
    end

    test "loses each group, with what it granted, when none is named",
         %{managing: managing, version: version, schema: schema} do
      checked(managing, version, nil)

      assert members("#{schema}_read") == [managing]
      assert members("#{schema}_write") == [managing]
    end

    test "keeps them while the role named does not pass its line",
         %{managing: managing, administrator: former, version: version, schema: schema} = c do
      checked(managing, version, "check_missing_#{System.unique_integer([:positive])}")

      assert members("#{schema}_read") == Enum.sort([managing, former, c.person])
    end

    # Roles are the server's: another entry with the same managing role on another database keeps
    # its own administrator.
    test "keeps the groups of a schema in another database",
         %{managing: managing, administrator: former, version: version, schema: schema} do
      Repo.query!("DROP SCHEMA #{schema}")
      named = "check_dba_other_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{named} NOLOGIN")

      checked(managing, version, named)

      assert former in members("#{schema}_read")
      refute named in members("#{schema}_read")
    end

    # A role that may create schemas here makes one of another database's groups' name.
    test "keeps the groups whose schema here another role than their owner role owns",
         %{managing: managing, administrator: former, version: version, schema: schema} do
      Repo.query!("DROP SCHEMA #{schema}")
      Repo.query!("CREATE SCHEMA #{schema}")
      named = "check_dba_planted_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{named} NOLOGIN")

      checked(managing, version, named)

      assert former in members("#{schema}_read")
      refute named in members("#{schema}_read")
    end

    test "keeps a group granted by another role than the managing role",
         %{managing: managing, administrator: administrator, version: version, schema: schema} do
      other = "check_other_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{other} NOLOGIN")
      Repo.query!("GRANT #{schema}_write TO #{other}")

      checked(managing, version, administrator)

      assert other in members("#{schema}_write")
    end
  end

  test "a superuser, a role that may create databases, or one that may not create roles fails",
       %{version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("CREATE ROLE check_super_#{suffix} SUPERUSER NOLOGIN")
    Repo.query!("CREATE ROLE check_createdb_#{suffix} CREATEDB CREATEROLE NOLOGIN")
    Repo.query!("CREATE ROLE check_plain_#{suffix} NOLOGIN")

    assert %{"superuser" => false} = lines(checked("check_super_#{suffix}", version, nil))

    assert %{"createDatabase" => false, "createRole" => true} =
             lines(checked("check_createdb_#{suffix}", version, nil))

    assert %{"createRole" => false} = lines(checked("check_plain_#{suffix}", version, nil))
  end

  # #1553: D-170's managing role has CREATEROLE and nothing else. REPLICATION streams the whole
  # server where the provider's pg_hba admits it, and BYPASSRLS reads past every row policy.
  test "a managing role that may replicate or bypass row security fails", %{version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("CREATE ROLE check_replication_#{suffix} NOLOGIN CREATEROLE REPLICATION")
    Repo.query!("CREATE ROLE check_bypass_#{suffix} NOLOGIN CREATEROLE BYPASSRLS")

    replication = checked("check_replication_#{suffix}", version, nil)
    assert %{"replication" => false, "bypassRls" => true} = lines(replication)
    refute ResourceCheck.fit?(replication)

    assert Enum.find(replication["checks"], &(&1["name"] == "replication"))["message"] ==
             "The managing role may replicate. Run ALTER ROLE with NOREPLICATION for it."

    bypass = checked("check_bypass_#{suffix}", version, nil)
    assert %{"replication" => true, "bypassRls" => false} = lines(bypass)

    assert Enum.find(bypass["checks"], &(&1["name"] == "bypassRls"))["message"] ==
             "The managing role may bypass row security. Run ALTER ROLE with NOBYPASSRLS for it."
  end

  test "a member of a predefined role or a provider's role, itself or through another, fails",
       %{managing: managing, version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("CREATE ROLE check_provider_#{suffix} NOLOGIN")
    Repo.query!("GRANT pg_read_all_data TO check_provider_#{suffix}")
    Repo.query!("GRANT check_provider_#{suffix} TO #{managing}")

    result = checked(managing, version, nil)

    assert %{"memberships" => false} = lines(result)
    refute ResourceCheck.fit?(result)

    assert memberships(result) ==
             "The managing role is a member of pg_read_all_data and 1 role of your own. " <>
               "Revoke each from it. \\du in psql lists them."
  end

  # #1716: every reader of the resource reads the line, and a role of the company's own can be a
  # person's, named by their address.
  test "a member of a person's role fails, and no line names that role",
       %{managing: managing, version: version} do
    prepared()
    person = "jan.#{System.unique_integer([:positive])}@acme.example"
    Repo.query!(~s|CREATE ROLE "#{person}" NOLOGIN|)
    Repo.query!(~s|GRANT "#{person}" TO #{managing}|)

    result = checked(managing, version, nil)

    assert memberships(result) ==
             "The managing role is a member of 1 role of your own. Revoke each from it. " <>
               "\\du in psql lists them."

    refute result |> Jason.encode!() |> String.contains?(person)
  end

  defp memberships(result),
    do: Enum.find(result["checks"], &(&1["name"] == "memberships"))["message"]

  # A role the managing role made, which another role then gave more rights.
  test "a member of an ehos_ role it made that may create databases or replicate fails",
       %{managing: managing, version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("SET LOCAL ROLE #{managing}")
    Repo.query!("SET LOCAL createrole_self_grant = ''")
    Repo.query!("CREATE ROLE ehos_check_powerful_#{suffix} NOLOGIN")
    Repo.query!("RESET ROLE")
    assert %{"memberships" => true} = lines(checked(managing, version, nil))

    for attribute <- ~w(CREATEDB REPLICATION BYPASSRLS) do
      Repo.query!("ALTER ROLE ehos_check_powerful_#{suffix} #{attribute}")
      result = checked(managing, version, nil)
      assert %{"memberships" => false} = lines(result), attribute
      assert memberships(result) =~ "The managing role made ehos_check_powerful_#{suffix}"
      Repo.query!("ALTER ROLE ehos_check_powerful_#{suffix} NO#{attribute}")
    end
  end

  # #1667: a role is the managing role's own only by the grant CREATE ROLE recorded, whose grantor
  # is the bootstrap superuser, as the provisioning Job's claim asks (Ehos.Operator.Provision).
  test "a member of an ehos_ role that another role made, or of its own granted again, fails",
       %{managing: managing, schema: schema, version: version} = context do
    prepared()
    groups(context)
    other = "check_other_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{other} NOLOGIN CREATEROLE")
    Repo.query!("SET LOCAL ROLE #{other}")
    Repo.query!("SET LOCAL createrole_self_grant = ''")
    Repo.query!("CREATE ROLE #{schema}_x_owner NOLOGIN")

    Repo.query!(
      "GRANT #{schema}_x_owner TO #{managing} WITH ADMIN TRUE, INHERIT FALSE, SET FALSE"
    )

    Repo.query!("RESET ROLE")

    result = checked(managing, version, nil)

    assert %{"memberships" => false} = lines(result)

    assert memberships(result) ==
             "The managing role is a member of #{schema}_x_owner. Revoke each from it."

    Repo.query!("REVOKE #{schema}_x_owner FROM #{managing} GRANTED BY #{other}")
    assert %{"memberships" => true} = lines(checked(managing, version, nil))

    Repo.query!("SET LOCAL ROLE #{managing}")
    Repo.query!("GRANT #{schema}_read TO #{managing} WITH INHERIT TRUE")
    Repo.query!("RESET ROLE")

    assert memberships(checked(managing, version, nil)) ==
             "The managing role made #{schema}_read, and holds each by another grant than " <>
               "CREATE ROLE's, or with INHERIT or SET, or a role has more rights than EHOS " <>
               "gives. Revoke each other grant, and the INHERIT and SET options, as their " <>
               "grantor, or as the managing role for a grant it made itself; keep the ADMIN " <>
               "OPTION. Undo with ALTER ROLE what was given to the role. \\drg in psql lists " <>
               "each grant with its grantor."

    # The fix the line gives keeps what the provisioning Job needs.
    Repo.query!("REVOKE #{schema}_read FROM #{managing} GRANTED BY #{managing}")
    assert %{"memberships" => true} = lines(checked(managing, version, nil))
  end

  test "a member granted a group twice is counted once, with every option either grant gives",
       %{managing: managing, administrator: administrator, schema: schema, version: version} =
         context do
    prepared()
    groups(context)
    Repo.query!("CREATE ROLE #{schema}_twice NOLOGIN")
    Repo.query!("GRANT #{schema}_read TO #{schema}_twice WITH INHERIT TRUE, SET FALSE")
    Repo.query!("SET LOCAL ROLE #{managing}")
    Repo.query!("GRANT #{schema}_read TO #{schema}_twice WITH INHERIT FALSE, SET TRUE")
    Repo.query!("RESET ROLE")

    [read, _write] = checked(managing, version, administrator)["groups"]

    assert read["members"] == 2

    assert Enum.find(read["listed"], &(&1["role"] == "#{schema}_twice")) ==
             %{"role" => "#{schema}_twice", "admin" => false, "inherit" => true, "set" => true}
  end

  test "PUBLIC holding CREATE or TEMPORARY on the database, or CONNECT on another, fails",
       %{managing: managing, version: version} do
    # As a new database is: PUBLIC holds TEMPORARY on it, and CONNECT on every other.
    result = checked(managing, version, nil)

    assert %{"publicDatabase" => false, "publicConnect" => false} = lines(result)

    prepared()
    Repo.query!("GRANT CREATE ON DATABASE #{database()} TO PUBLIC")
    Repo.query!("GRANT CONNECT ON DATABASE template1 TO PUBLIC")
    result = checked(managing, version, nil)

    assert %{"publicDatabase" => false, "publicConnect" => false} = lines(result)

    assert Enum.find(result["checks"], &(&1["name"] == "publicConnect"))["message"] ==
             "PUBLIC may connect to template1. Run REVOKE CONNECT ON DATABASE ... FROM PUBLIC " <>
               "for each."
  end

  # D-189: the roles EHOS makes connect through their own grant, so PUBLIC needs CONNECT on no
  # database, the entry's own included, and a second database of EHOS on the server passes too.
  test "PUBLIC holding CONNECT on the entry's own database fails", %{
    managing: managing,
    version: version
  } do
    prepared()
    Repo.query!(~s|GRANT CONNECT ON DATABASE "#{database()}" TO PUBLIC|)
    result = checked(managing, version, nil)

    assert %{"publicConnect" => false} = lines(result)

    assert Enum.find(result["checks"], &(&1["name"] == "publicConnect"))["message"] ==
             "PUBLIC may connect to #{database()}. Run REVOKE CONNECT ON DATABASE ... FROM " <>
               "PUBLIC for each."
  end

  # D-189: a GRANT without the grant option only warns, so the provisioning Job would grant
  # nothing.
  test "a managing role that may not grant CONNECT on the database fails", %{version: version} do
    prepared()
    managing = "check_nogrant_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{managing}")
    result = checked(managing, version, nil)

    assert %{"grantConnect" => false} = lines(result)
    refute ResourceCheck.fit?(result)

    assert Enum.find(result["checks"], &(&1["name"] == "grantConnect"))["message"] ==
             "The managing role may not grant CONNECT on the database. As the owner of the " <>
               "database, run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION."
  end

  test "a managing role that failed a line grants the administrator nothing",
       %{managing: managing, administrator: administrator, version: version} = context do
    # PUBLIC keeps TEMPORARY and CONNECT, as on a new server: the preparation is not done.
    groups(context)

    result = checked(managing, version, administrator)

    assert %{"publicDatabase" => false, "administratorRole" => true} = lines(result)
    assert Enum.all?(result["groups"], &(&1["listed"] == []))
  end

  test "an administrator's role that is missing, the managing role, or a provider's fails",
       %{managing: managing, version: version} do
    prepared()

    for administrator <- ["check_missing_#{System.unique_integer([:positive])}", managing] do
      assert %{"administratorRole" => false} = lines(checked(managing, version, administrator))
    end

    assert %{"administratorRole" => false} =
             lines(checked(managing, version, "pg_read_all_data"))

    Repo.query!("CREATE ROLE cloudsqlsuperuser NOLOGIN")

    assert %{"administratorRole" => false} =
             lines(checked(managing, version, "cloudsqlsuperuser"))
  end

  # D-170: the role can be a person's address, and the lines go to every reader of a resource.
  test "no line names the administrator's role, passed or failed",
       %{managing: managing, administrator: administrator, version: version} do
    prepared()
    missing = "check_missing_#{System.unique_integer([:positive])}"

    for role <- [administrator, missing, "pg_read_all_data"] do
      %{"checks" => lines} = checked(managing, version, role)
      assert %{"message" => message} = Enum.find(lines, &(&1["name"] == "administratorRole"))
      refute message =~ role
    end
  end

  test "a server before PostgreSQL 16, or of another major version than listed, fails at once" do
    old = fn _sql, [] -> [[150_007, "15.7"]] end

    assert ResourceCheck.checked(old, 15, nil, []) == %{
             "checks" => [
               %{
                 "name" => "version",
                 "passed" => false,
                 "message" =>
                   "The server runs PostgreSQL 15; EHOS needs 16 or later. Upgrade the server."
               }
             ],
             "serverVersion" => "15.7"
           }

    newer = fn _sql, [] -> [[170_002, "17.2"]] end

    assert %{"checks" => [%{"name" => "version", "passed" => false}]} =
             ResourceCheck.checked(newer, 16, nil, [])
  end

  # D-170: the probe without TLS sends a password of its own, so a server that asks for one there
  # fails the line, whether it then takes it or not.
  test "a server that asks for a password without TLS fails, one that refuses before passes" do
    asked = %Postgrex.Error{postgres: %{code: :invalid_password, message: "password failed"}}

    refused = %Postgrex.Error{
      postgres: %{
        code: :invalid_authorization_specification,
        message: "no pg_hba.conf entry",
        routine: "ClientAuthentication"
      }
    }

    assert ResourceCheck.plain_line({:error, asked})["passed"] == false
    assert ResourceCheck.plain_line({:error, refused})["passed"] == true
    assert ResourceCheck.plain_line({:ok, :not_a_connection})["passed"] == false

    ldap = %Postgrex.Error{
      postgres: %{
        code: :invalid_authorization_specification,
        message: "LDAP authentication failed for user \"x\"",
        routine: "auth_failed"
      }
    }

    assert ResourceCheck.plain_line({:error, ldap})["passed"] == false

    full = %Postgrex.Error{
      postgres: %{code: :too_many_connections, message: "sorry, too many clients already"}
    }

    assert ResourceCheck.plain_line({:error, full})["passed"] == false
  end

  test "a failed connection says which of the first lines failed" do
    tls = %DBConnection.ConnectionError{message: "ssl connect: Unknown CA"}

    assert Enum.map(ResourceCheck.failed_connection(tls), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", false}]

    no_tls = %Postgrex.Error{message: "ssl not available"}

    assert Enum.map(ResourceCheck.failed_connection(no_tls), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", false}]

    closed = %DBConnection.ConnectionError{message: "ssl recv (idle): closed"}

    assert Enum.map(ResourceCheck.failed_connection(closed), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", true}, {"signIn", false}]

    refused = %Postgrex.Error{
      postgres: %{code: :invalid_password, message: "password authentication failed"}
    }

    assert Enum.map(ResourceCheck.failed_connection(refused), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", true}, {"signIn", false}]
  end

  @tag :tmp_dir
  test "connects verified against the entry's CA by the host's name, or without TLS to see it refused",
       %{tmp_dir: dir} do
    env = %{
      "PGHOST" => "billing-db.example.com",
      "PGPORT" => "6432",
      "PGDATABASE" => "ehos",
      "PGUSER" => "manager",
      "PGPASSWORD" => "secret",
      "PGSSLROOTCERT" => Path.join(dir, "ca.crt")
    }

    File.write!(env["PGSSLROOTCERT"], pem(certificate()))
    tls = ResourceCheck.connection(env, ResourceCheck.ca(env))

    assert {tls[:hostname], tls[:port], tls[:database], tls[:ssl]} ==
             {"billing-db.example.com", 6432, "ehos", [cacerts: [certificate()]]}

    assert ResourceCheck.connection(env, :plain)[:ssl] == false
    assert ResourceCheck.connection(env, :plain)[:connect_timeout] == 10_000
  end

  # #3085: as the grants Job's, the check's first query waits for a first connection that is
  # slower than DBConnection's queue drops a request at by default, about 4 s.
  test "its first query waits for a first connection slower than DBConnection's queue" do
    config = Keyword.take(Ehos.Repo.config(), [:hostname, :port, :database, :username, :password])

    env = %{
      "PGHOST" => config[:hostname],
      "PGPORT" => Integer.to_string(config[:port] || 5432),
      "PGDATABASE" => config[:database],
      "PGUSER" => config[:username],
      "PGPASSWORD" => config[:password] || ""
    }

    slow = fn options ->
      Process.sleep(5_000)
      options
    end

    {:ok, conn} =
      env
      |> ResourceCheck.connection(:plain)
      |> Keyword.put(:configure, slow)
      |> Postgrex.start_link()

    assert {:ok, :ok} = Postgrex.transaction(conn, fn _conn -> :ok end)
  end

  # D-240: the entry's value reaches Postgrex; the probe without TLS has no channel to bind, and
  # must still see a server that asks for a password in clear.
  @tag :tmp_dir
  @tag evidence: "D-240"
  test "binds as PGCHANNELBINDING says, require when it is not set, and the probe without TLS never",
       %{tmp_dir: dir} do
    env = variables(dir, 5432)
    ca = ResourceCheck.ca(env)

    assert ResourceCheck.connection(env, ca)[:channel_binding] == :require

    for {value, binding} <- [{"require", :require}, {"prefer", :prefer}, {"disable", :disable}] do
      lowered = Map.put(env, "PGCHANNELBINDING", value)

      assert ResourceCheck.connection(lowered, ca)[:channel_binding] == binding
      assert ResourceCheck.connection(lowered, :plain)[:channel_binding] == :disable
    end

    assert_raise ArgumentError, ~r/\APGCHANNELBINDING is not require, prefer or disable/, fn ->
      ResourceCheck.connection(Map.put(env, "PGCHANNELBINDING", "allow"), ca)
    end
  end

  # D-240: each refusal of Postgrex at require gives the line of its own, which says why and which
  # value of the entry would work; so does PostgreSQL's refusal of a binding to another channel.
  @tag evidence: "D-240"
  test "a sign-in that cannot be bound fails the channelBinding line, which names the value that would work" do
    for {error, message} <- [
          {%Postgrex.Error{
             message: "channel binding is required but the server did not use it"
           },
           "The server asks for the password in clear or as md5, or signs the role in " <>
             "unproved. Store the managing role's password as SCRAM-SHA-256, or set the " <>
             "entry's channelBinding to prefer."},
          {%Postgrex.Error{
             message: "channel binding is required but the server certificate has no usable hash"
           },
           "The server's certificate has no hash to bind the sign-in to, as with an Ed25519 " <>
             "key. Give the server an RSA or ECDSA certificate, or set the entry's " <>
             "channelBinding to prefer."},
          {%Postgrex.Error{
             message:
               "channel binding is required but not offered by the server, or the connection " <>
                 "is not using SSL"
           },
           "The server does not offer a bound sign-in, SCRAM-SHA-256-PLUS. Set the entry's " <>
             "channelBinding to prefer, or to disable behind a proxy that ends TLS."},
          {%Postgrex.Error{
             postgres: %{
               code: :invalid_authorization_specification,
               message: "SCRAM channel binding check failed",
               routine: "read_client_final_message"
             }
           },
           "The server refuses the binding of the sign-in, as behind a proxy that ends TLS. " <>
             "Set the entry's channelBinding to disable."},
          {%Postgrex.Error{
             postgres: %{
               code: :invalid_authorization_specification,
               message: "SCRAM channel binding negotiation error",
               routine: "read_client_first_message"
             }
           },
           "The server refuses the binding of the sign-in, as behind a proxy that ends TLS. " <>
             "Set the entry's channelBinding to disable."}
        ] do
      assert ResourceCheck.failed_connection(error) == [
               %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
               %{
                 "name" => "certificate",
                 "passed" => true,
                 "message" => "Its certificate verifies by name against the entry's ca."
               },
               %{
                 "name" => "channelBinding",
                 "passed" => false,
                 "message" =>
                   message <>
                     " Lower it only for a server you know cannot bind, such as one whose " <>
                     "provider says so, or one you know is behind a proxy that ends TLS."
               }
             ]
    end
  end

  # PostgreSQL raises 28000 in these routines for the binding alone; a malformed SCRAM message
  # there is a protocol violation, and is the server's refusal of the sign-in.
  test "names a SCRAM protocol violation as the server's refusal, not as the binding" do
    error = %Postgrex.Error{
      postgres: %{
        code: :protocol_violation,
        message: "malformed SCRAM message",
        routine: "read_client_first_message"
      }
    }

    assert ResourceCheck.failed_connection(error) == [
             %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
             %{
               "name" => "certificate",
               "passed" => true,
               "message" => "Its certificate verifies by name against the entry's ca."
             },
             %{
               "name" => "signIn",
               "passed" => false,
               "message" =>
                 "The server refuses the managing role: malformed SCRAM message. Correct the " <>
                   "password in its managingRoleSecret, or the role's rights."
             }
           ]
  end

  # D-240: a lowered entry is not a failure, and says what it leaves open and what to do.
  @tag evidence: "D-240"
  test "a lowered channel binding passes its line with a warning to rotate the password" do
    risk =
      "Whoever holds a certificate from the entry's ca on the path can take the managing " <>
        "role's password, or pass its sign-in on. If the path may have been held, rotate the " <>
        "password."

    assert ResourceCheck.channel_binding_line(:require, :bound) == %{
             "name" => "channelBinding",
             "passed" => true,
             "message" => "The managing role's sign-in is bound to the TLS channel."
           }

    for entry <- [:prefer, :disable] do
      assert ResourceCheck.channel_binding_line(entry, :refused) == %{
               "name" => "channelBinding",
               "passed" => true,
               "message" =>
                 "The server does not bind the sign-in to the TLS channel, and the entry sets " <>
                   "channelBinding to #{entry}. " <> risk
             }

      assert ResourceCheck.channel_binding_line(entry, :bound) == %{
               "name" => "channelBinding",
               "passed" => true,
               "message" =>
                 "The server binds the sign-in to the TLS channel, but the entry sets " <>
                   "channelBinding to #{entry}. Set it to require. " <> risk
             }
    end
  end

  # #1747: a CA the kubelet swaps between the comparison and the handshake is not the one verified
  # against: the connection is given what was read and compared.
  @tag :tmp_dir
  test "verifies against the CA it read once, though the file changes after", %{tmp_dir: dir} do
    env = %{
      "PGHOST" => "billing-db.example.com",
      "PGPORT" => "5432",
      "PGDATABASE" => "ehos",
      "PGUSER" => "manager",
      "PGPASSWORD" => "secret",
      "PGSSLROOTCERT" => Path.join(dir, "ca.crt")
    }

    File.write!(env["PGSSLROOTCERT"], pem(certificate()))
    ca = ResourceCheck.ca(env)
    File.write!(env["PGSSLROOTCERT"], pem(certificate("another")))

    assert ResourceCheck.connection(env, ca)[:ssl] == [cacerts: [certificate()]]

    assert ResourceCheck.signed_in_with(env, ca)["caDigest"] ==
             :sha256 |> :crypto.hash(pem(certificate())) |> Base.encode16(case: :lower)
  end

  @tag :tmp_dir
  test "reads no certificate from a CA that is not PEM", %{tmp_dir: dir} do
    path = Path.join(dir, "ca.crt")
    File.write!(path, "-----BEGIN CERTIFICATE-----\nnot PEM\n")

    ca = ResourceCheck.ca(%{"PGSSLROOTCERT" => path})
    assert ca.certificates == []

    # The test database's server answers: a CA with no certificate fails before any connection.
    env = Map.put(variables(dir, Repo.config()[:port]), "PGSSLROOTCERT", path)

    assert {:failed, [%{"name" => "certificate", "passed" => false}]} =
             ResourceCheck.reached(ResourceCheck.connection(env, ca))
  end

  # Two CAs' certificates, made once for the module.
  @certificates Map.new(
                  ["resource-ca", "another"],
                  &{&1, :public_key.pkix_test_root_cert(&1, key: {:namedCurve, :secp256r1}).cert}
                )

  defp certificate(name \\ "resource-ca"), do: Map.fetch!(@certificates, name)

  defp pem(der), do: :public_key.pem_encode([{:Certificate, der, :not_encrypted}])

  test "a connection that fails for another reason says the server does not answer" do
    assert [%{"name" => "reachable", "passed" => false, "message" => message}] =
             ResourceCheck.failed_connection(%RuntimeError{message: "closed"})

    assert message ==
             "The server does not answer: closed. Check the host, the port and the address " <>
               "ranges of its entry."
  end

  describe "a run of the Job" do
    setup :verify_on_exit!

    @tag :tmp_dir
    test "prints that a server without TLS answers and does not offer it", %{tmp_dir: dir} do
      mock_variables(variables(dir, Repo.config()[:port]))

      assert printed_result() == [
               %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
               %{
                 "name" => "certificate",
                 "passed" => false,
                 "message" => "The server does not offer TLS. Turn on TLS on the server."
               }
             ]
    end

    @tag :tmp_dir
    test "prints that nothing answers at a closed port", %{tmp_dir: dir} do
      mock_variables(variables(dir, 1))

      assert [%{"name" => "reachable", "passed" => false}] = printed_result()
    end
  end

  # D-240: the Job, pointed at the impostor of Ehos.FakePostgres, which holds a certificate from
  # the entry's ca. At require it sends no password and fails channelBinding. An entry lowered to
  # prefer tries require first, and then sends the password: the refusal comes from the value.
  describe "a run of the Job against an impostor database" do
    setup :verify_on_exit!

    @describetag :tmp_dir
    @describetag :capture_log
    @describetag evidence: "D-240"

    test "sends no password at require to a server that asks for it in clear", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)
      mock_variables(impostor_variables(server, dir, "require"))

      assert [_reachable, _certificate, %{"name" => "channelBinding", "passed" => false}] =
               printed_result()

      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), :terminate]
      refute_receive {Ehos.FakePostgres, :connection, _more}, 200
    end

    test "sends no md5 digest when PGCHANNELBINDING is not set", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:md5)
      mock_variables(impostor_variables(server, dir, nil))

      assert [_reachable, _certificate, %{"name" => "channelBinding", "passed" => false}] =
               printed_result()

      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), :terminate]
    end

    test "names prefer for a server that offers SCRAM-SHA-256 without binding", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:scram)
      mock_variables(impostor_variables(server, dir, "require"))

      assert [_reachable, _certificate, %{"name" => "channelBinding", "message" => message}] =
               printed_result()

      assert message =~ "Set the entry's channelBinding to prefer"
      assert_receive {Ehos.FakePostgres, :connection, received}
      assert received == [impostor_startup(), :terminate]
    end

    test "tries require first at prefer, then sends the password the entry lets go", %{
      tmp_dir: dir
    } do
      server = Ehos.FakePostgres.start!(:cleartext)
      mock_variables(impostor_variables(server, dir, "prefer"))

      # The impostor closes once it has the password: the certificate verified, the sign-in ended.
      assert printed_result() == [
               %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
               %{
                 "name" => "certificate",
                 "passed" => true,
                 "message" => "Its certificate verifies by name against the entry's ca."
               },
               %{
                 "name" => "signIn",
                 "passed" => false,
                 "message" =>
                   "The server closed the connection during the sign-in: ssl recv (idle): " <>
                     "closed. Read the server's log for why it ended the sign-in."
               }
             ]

      assert_receive {Ehos.FakePostgres, :connection, first}
      assert_receive {Ehos.FakePostgres, :connection, second}
      assert first == [impostor_startup(), :terminate]
      assert second == [impostor_startup(), {:password, "the-managing-password"}]
    end
  end

  # #1720: what the provisioning Job holds itself to, read the same way by both Jobs.
  @tag :tmp_dir
  test "says what it signs in with: the CA's SHA-256 and the managing role", %{tmp_dir: dir} do
    env = variables(dir, 1)
    File.write!(env["PGSSLROOTCERT"], "-----BEGIN CERTIFICATE-----\n")

    assert ResourceCheck.signed_in_with(env, ResourceCheck.ca(env)) == %{
             "caDigest" =>
               :sha256
               |> :crypto.hash("-----BEGIN CERTIFICATE-----\n")
               |> Base.encode16(case: :lower),
             "role" => Repo.config()[:username]
           }
  end

  # The test database's server, as the Job's variables name a database outside.
  defp variables(dir, port) do
    ca = Path.join(dir, "ca.crt")
    File.write!(ca, pem(certificate()))
    config = Repo.config()

    %{
      "PGHOST" => config[:hostname],
      "PGPORT" => to_string(port),
      "PGDATABASE" => config[:database],
      "PGUSER" => config[:username],
      "PGPASSWORD" => config[:password],
      "PGSSLROOTCERT" => ca,
      "EHOS_RESOURCE_VERSION" => "16"
    }
  end

  # The Job's variables, as Ehos.Operator.ResourceCheckJob sets them, for the impostor at `server`.
  defp impostor_variables(server, dir, channel_binding) do
    ca = Path.join(dir, "impostor-ca.crt")

    File.write!(
      ca,
      :public_key.pem_encode(Enum.map(server.cacerts, &{:Certificate, &1, :not_encrypted}))
    )

    env = %{
      "PGHOST" => "localhost",
      "PGPORT" => Integer.to_string(server.port),
      "PGDATABASE" => "ehos",
      "PGUSER" => "ehos_manager",
      "PGPASSWORD" => "the-managing-password",
      "PGSSLROOTCERT" => ca,
      "EHOS_RESOURCE_VERSION" => "17"
    }

    with_channel_binding(env, channel_binding)
  end

  defp with_channel_binding(env, nil), do: env
  defp with_channel_binding(env, value), do: Map.put(env, "PGCHANNELBINDING", value)

  defp impostor_startup do
    {:startup,
     %{
       "user" => "ehos_manager",
       "database" => "ehos",
       "application_name" => "ehos-resource-check",
       "statement_timeout" => "20000"
     }}
  end

  defp printed_result do
    output = capture_io(&ResourceCheck.run/0)
    assert {:ok, %{"checks" => checks}} = ResourceCheckJob.result(output)
    checks
  end

  defp mock_variables(variables),
    do: expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)

  defp privilege?(sql), do: match?(%{rows: [[true]]}, Repo.query!(sql))
end

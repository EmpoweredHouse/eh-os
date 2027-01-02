defmodule Ehos.Operator.GrantsTest do
  # D-54: the grants CloudNativePG does not manage, run as the schema's owner. Checked against the
  # test database's PostgreSQL, inside the sandbox's transaction, so the roles and the schema it
  # makes are rolled back with it.
  use Ehos.DataCase, async: true

  import Hammox

  alias Ehos.Operator.Grants
  alias Ehos.Operator.JobConnection

  @moduletag evidence: "D-54"

  doctest Grants
  doctest Ehos.Operator.JobEnvironment
  doctest JobConnection

  setup :verify_on_exit!

  setup do
    suffix = System.unique_integer([:positive])
    schema = "grants_test_#{suffix}"
    owner = "#{schema}_owner"
    runtime = "#{schema}_app"
    # D-171: the schema's group roles, and a session's role in each.
    read = "#{schema}_read"
    write = "#{schema}_write"

    # The instance's ehos_sessions (D-171), a role of the test's own: a role's name is the server's.
    sessions = "#{schema}_sessions"

    for sql <- [
          "CREATE ROLE #{owner} NOLOGIN",
          "CREATE ROLE #{runtime} NOLOGIN",
          "CREATE ROLE #{read} NOLOGIN",
          "CREATE ROLE #{write} NOLOGIN",
          "CREATE ROLE #{read}_member NOLOGIN IN ROLE #{read}",
          "CREATE ROLE #{write}_member NOLOGIN IN ROLE #{write}",
          "CREATE ROLE #{sessions} NOLOGIN CREATEROLE",
          "CREATE SCHEMA #{schema} AUTHORIZATION #{owner}",
          # A table and a routine the owner created before the grants, as a first migration might.
          "SET LOCAL ROLE #{owner}",
          "CREATE TABLE #{schema}.before (id bigserial PRIMARY KEY)",
          "CREATE FUNCTION #{schema}.before_f() RETURNS int LANGUAGE sql AS 'SELECT 1'"
        ] do
      Repo.query!(sql)
    end

    %{
      schema: schema,
      owner: owner,
      runtime: runtime,
      sessions: sessions,
      read: read,
      write: write
    }
  end

  defp granted(%{schema: schema, owner: owner, runtime: runtime, sessions: sessions}) do
    for statement <- Grants.statements(schema, owner, runtime, sessions),
        do: Repo.query!(statement)
  end

  defp privilege?(sql), do: match?(%{rows: [[true]]}, Repo.query!(sql))

  # Runs `sql`, one statement or several, as `role` in a savepoint, rolled back with the role, so
  # a refusal leaves the test's transaction usable; answers the first refusal, or the last result.
  defp as_member(role, sql) do
    {:error, result} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL ROLE #{role}")
        Repo.rollback(sql |> List.wrap() |> Enum.reduce_while(nil, &query_until_refused/2))
      end)

    result
  end

  defp query_until_refused(sql, _last) do
    case Repo.query(sql) do
      {:ok, _result} = ok -> {:cont, ok}
      {:error, _error} = error -> {:halt, error}
    end
  end

  test "the runtime role may use the schema, and read and write every table, before and after",
       %{schema: schema, owner: owner, runtime: runtime} = context do
    granted(context)

    # A table the owner creates afterwards gets the default privileges.
    Repo.query!("CREATE TABLE #{schema}.after (id bigserial PRIMARY KEY)")
    Repo.query!("RESET ROLE")

    assert privilege?("SELECT has_schema_privilege('#{runtime}', '#{schema}', 'USAGE')")
    refute privilege?("SELECT has_schema_privilege('#{runtime}', '#{schema}', 'CREATE')")

    for table <- ["before", "after"],
        privilege <- ~w(SELECT INSERT UPDATE DELETE) do
      assert privilege?(
               "SELECT has_table_privilege('#{runtime}', '#{schema}.#{table}', '#{privilege}')"
             ),
             "#{runtime} lacks #{privilege} on #{table}"
    end

    # Its requests cannot change the tables' structure or empty them wholesale.
    for privilege <- ~w(TRUNCATE REFERENCES TRIGGER) do
      refute privilege?(
               "SELECT has_table_privilege('#{runtime}', '#{schema}.after', '#{privilege}')"
             )
    end

    for sequence <- ["before_id_seq", "after_id_seq"] do
      assert privilege?(
               "SELECT has_sequence_privilege('#{runtime}', '#{schema}.#{sequence}', 'USAGE')"
             )
    end

    %{rows: [[settings]]} =
      Repo.query!(
        "SELECT setconfig FROM pg_db_role_setting JOIN pg_roles ON setrole = oid " <>
          "WHERE rolname = '#{owner}'"
      )

    assert ~s|search_path="#{schema}"| in settings or "search_path=#{schema}" in settings
  end

  # D-171: a session's role, a member of one group, reads the schema, and writes its rows only
  # through the write group, on tables made before the grants and after.
  test "a member of the read group reads every table, and of the write group writes its rows",
       %{schema: schema, read: read, write: write} = context do
    granted(context)
    Repo.query!("CREATE TABLE #{schema}.after (id bigserial PRIMARY KEY)")
    Repo.query!("RESET ROLE")

    for member <- ["#{read}_member", "#{write}_member"] do
      assert privilege?("SELECT has_schema_privilege('#{member}', '#{schema}', 'USAGE')")
      refute privilege?("SELECT has_schema_privilege('#{member}', '#{schema}', 'CREATE')")

      for table <- ["before", "after"] do
        assert privilege?(
                 "SELECT has_table_privilege('#{member}', '#{schema}.#{table}', 'SELECT')"
               ),
               "#{member} cannot read #{table}"

        assert privilege?(
                 "SELECT has_sequence_privilege('#{member}', '#{schema}.#{table}_id_seq', 'SELECT')"
               )

        for privilege <- ~w(TRUNCATE REFERENCES TRIGGER) do
          refute privilege?(
                   "SELECT has_table_privilege('#{member}', '#{schema}.#{table}', '#{privilege}')"
                 )
        end
      end
    end

    for table <- ["before", "after"] do
      for privilege <- ~w(INSERT UPDATE DELETE) do
        assert privilege?(
                 "SELECT has_table_privilege('#{write}_member', '#{schema}.#{table}', '#{privilege}')"
               ),
               "#{write}_member lacks #{privilege} on #{table}"

        refute privilege?(
                 "SELECT has_table_privilege('#{read}_member', '#{schema}.#{table}', '#{privilege}')"
               ),
               "#{read}_member has #{privilege} on #{table}"
      end

      assert privilege?(
               "SELECT has_sequence_privilege('#{write}_member', '#{schema}.#{table}_id_seq', 'USAGE')"
             )

      refute privilege?(
               "SELECT has_sequence_privilege('#{read}_member', '#{schema}.#{table}_id_seq', 'USAGE')"
             )
    end
  end

  # D-171: a session gives nothing on, and calls no routine of the schema itself (D-191).
  test "gives the groups nothing they may grant on, and no routine",
       %{schema: schema, read: read, write: write} = context do
    granted(context)
    Repo.query!("CREATE FUNCTION #{schema}.after_f() RETURNS int LANGUAGE sql AS 'SELECT 2'")
    Repo.query!("CREATE TABLE #{schema}.after (id bigserial PRIMARY KEY)")
    Repo.query!("RESET ROLE")

    for group <- [read, write] do
      for routine <- ["before_f()", "after_f()"] do
        refute privilege?(
                 "SELECT has_function_privilege('#{group}', '#{schema}.#{routine}', 'EXECUTE')"
               ),
               "#{group} executes #{routine}"
      end

      refute privilege?(
               "SELECT has_schema_privilege('#{group}', '#{schema}', 'USAGE WITH GRANT OPTION')"
             )

      for table <- ["before", "after"] do
        refute privilege?(
                 "SELECT has_table_privilege('#{group}', '#{schema}.#{table}', " <>
                   "'SELECT WITH GRANT OPTION')"
               )
      end
    end

    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT count(*) FROM pg_default_acl, aclexplode(defaclacl) acl " <>
                 "WHERE acl.grantee IN ('#{read}'::regrole, '#{write}'::regrole) " <>
                 "AND acl.is_grantable"
             )
  end

  # D-191: PostgreSQL checks EXECUTE as the session's role when it calls a routine for it, so a
  # default or a view that calls one of the schema's routines refuses a session.
  test "a member of a group is refused a statement for which PostgreSQL calls a schema routine",
       %{schema: schema, read: read, write: write} = context do
    granted(context)

    for sql <- [
          "CREATE FUNCTION #{schema}.key() RETURNS uuid LANGUAGE sql AS 'SELECT uuidv7()'",
          "CREATE TABLE #{schema}.keyed (id uuid PRIMARY KEY DEFAULT #{schema}.key(), v int)",
          "CREATE TABLE #{schema}.built_in (id uuid PRIMARY KEY DEFAULT uuidv7(), v int)",
          "CREATE VIEW #{schema}.keys AS SELECT #{schema}.key() AS id"
        ],
        do: Repo.query!(sql)

    Repo.query!("RESET ROLE")

    assert {:error,
            %Postgrex.Error{
              postgres: %{
                code: :insufficient_privilege,
                message: "permission denied for function key"
              }
            }} = as_member("#{write}_member", "INSERT INTO #{schema}.keyed (v) VALUES (1)")

    for member <- ["#{read}_member", "#{write}_member"] do
      assert {:error,
              %Postgrex.Error{
                postgres: %{
                  code: :insufficient_privilege,
                  message: "permission denied for function key"
                }
              }} = as_member(member, "SELECT * FROM #{schema}.keys")
    end

    # What a person or the application can do instead: give the key, or use PostgreSQL's own default.
    assert {:ok, %{num_rows: 1}} =
             as_member(
               "#{write}_member",
               "INSERT INTO #{schema}.keyed (id, v) VALUES (gen_random_uuid(), 1)"
             )

    assert {:ok, %{num_rows: 1}} =
             as_member("#{write}_member", "INSERT INTO #{schema}.built_in (v) VALUES (1)")
  end

  # D-191: PostgreSQL checks a trigger's function at CREATE TRIGGER, not when it fires, so a
  # session's write runs a SECURITY DEFINER trigger function as the owner, whatever the grants say.
  test "a write by a member of the write group runs a SECURITY DEFINER trigger as the owner",
       %{schema: schema, owner: owner, write: write} = context do
    granted(context)

    for sql <- [
          "CREATE TABLE #{schema}.seen (by name)",
          "CREATE FUNCTION #{schema}.note() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER " <>
            "AS $$ BEGIN INSERT INTO #{schema}.seen VALUES (current_user); RETURN NEW; END $$",
          "CREATE TABLE #{schema}.noted (v int)",
          "CREATE TRIGGER note AFTER INSERT ON #{schema}.noted " <>
            "FOR EACH ROW EXECUTE FUNCTION #{schema}.note()"
        ],
        do: Repo.query!(sql)

    Repo.query!("RESET ROLE")

    refute privilege?("SELECT has_function_privilege('#{write}', '#{schema}.note()', 'EXECUTE')")

    assert {:ok, %{rows: [[^owner]]}} =
             as_member("#{write}_member", [
               "INSERT INTO #{schema}.noted VALUES (1)",
               "SELECT by FROM #{schema}.seen"
             ])
  end

  test "runs again with the same result", %{schema: schema, runtime: runtime} = context do
    for _twice <- 1..2, do: granted(context)

    Repo.query!("RESET ROLE")
    assert privilege?("SELECT has_table_privilege('#{runtime}', '#{schema}.before', 'SELECT')")
  end

  # D-171: what a version from 0.24.0 to 0.28.0 granted ehos_sessions, and what it granted on to
  # a session's role a test left, goes, so nothing of the schema keeps the role from being dropped.
  test "takes back everything step 2's grants gave the managing role, so it can be dropped",
       context do
    %{schema: schema, owner: owner, sessions: sessions} = context
    left = "#{schema}_left"

    for privileges <- [
          "USAGE ON SCHEMA #{schema}",
          "SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA #{schema}",
          "USAGE, SELECT ON ALL SEQUENCES IN SCHEMA #{schema}"
        ],
        do: Repo.query!("GRANT #{privileges} TO #{sessions} WITH GRANT OPTION")

    for objects <- ["SELECT, INSERT, UPDATE, DELETE ON TABLES", "USAGE, SELECT ON SEQUENCES"],
        do:
          Repo.query!(
            "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
              "GRANT #{objects} TO #{sessions} WITH GRANT OPTION"
          )

    for sql <- [
          "RESET ROLE",
          "CREATE ROLE #{left} NOLOGIN",
          "SET LOCAL ROLE #{sessions}",
          "GRANT SELECT ON #{schema}.before TO #{left}",
          "SET LOCAL ROLE #{owner}"
        ],
        do: Repo.query!(sql)

    granted(context)
    Repo.query!("RESET ROLE")

    refute privilege?("SELECT has_schema_privilege('#{sessions}', '#{schema}', 'USAGE')")
    refute privilege?("SELECT has_table_privilege('#{sessions}', '#{schema}.before', 'SELECT')")
    refute privilege?("SELECT has_table_privilege('#{left}', '#{schema}.before', 'SELECT')")

    refute privilege?(
             "SELECT has_sequence_privilege('#{sessions}', '#{schema}.before_id_seq', 'USAGE')"
           )

    # No default privilege names it, and the drop that CloudNativePG runs succeeds.
    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT count(*) FROM pg_default_acl, aclexplode(defaclacl) acl " <>
                 "WHERE acl.grantee = '#{sessions}'::regrole"
             )

    assert %{command: :drop_role} = Repo.query!("DROP ROLE #{sessions}")
  end

  test "runs where the managing role is not there, as on an instance made since", context do
    %{schema: schema, owner: owner, runtime: runtime} = context

    for statement <- Grants.statements(schema, owner, runtime, "#{schema}_none"),
        do: Repo.query!(statement)

    Repo.query!("RESET ROLE")
    assert privilege?("SELECT has_table_privilege('#{runtime}', '#{schema}.before', 'SELECT')")
  end

  # D-116, D-171: no role but the runtime role and the owner calls a routine the migrations made,
  # before the grants or after.
  test "only the runtime role and the owner execute the schema's routines", context do
    %{schema: schema, owner: owner, runtime: runtime, sessions: sessions} = context
    granted(context)
    Repo.query!("CREATE FUNCTION #{schema}.after_f() RETURNS int LANGUAGE sql AS 'SELECT 2'")
    Repo.query!("CREATE PROCEDURE #{schema}.after_p() LANGUAGE sql AS 'SELECT 3'")
    Repo.query!("RESET ROLE")

    for routine <- ["before_f()", "after_f()", "after_p()"] do
      assert privilege?(
               "SELECT has_function_privilege('#{runtime}', '#{schema}.#{routine}', 'EXECUTE')"
             )

      assert privilege?(
               "SELECT has_function_privilege('#{owner}', '#{schema}.#{routine}', 'EXECUTE')"
             )

      for role <- [sessions, "public"] do
        refute privilege?(
                 "SELECT has_function_privilege('#{role}', '#{schema}.#{routine}', 'EXECUTE')"
               ),
               "#{role} executes #{routine}"
      end
    end
  end

  test "refuses a name the binding would not derive, rather than quote it into SQL" do
    assert_raise ArgumentError, fn ->
      Grants.statements(~s|x"; DROP|, ~s|x"; DROP_owner|, ~s|x"; DROP_app|)
    end
  end

  # Its last statement changes the connecting role's settings: never another role's.
  test "refuses roles that are not the schema's own" do
    for {owner, runtime} <- [{"ehos", "s_app"}, {"s_owner", "ehos"}, {"t_owner", "t_app"}] do
      assert_raise ArgumentError, fn -> Grants.statements("s", owner, runtime) end
    end
  end

  test "connects with TLS verified against the data CA's copy, and waits a bounded time" do
    options =
      Grants.connection(%{
        "PGHOST" => "shared-rw.ehos-data.svc",
        "PGDATABASE" => "apps",
        "PGUSER" => "ehos_ledger_production_owner",
        "PGPASSWORD" => "not-a-password",
        "PGSSLROOTCERT" => "/etc/ehos/data-ca/ca.crt"
      })

    assert options[:ssl] == [cacertfile: "/etc/ehos/data-ca/ca.crt"]
    assert options[:hostname] == "shared-rw.ehos-data.svc"
    assert options[:port] == 5432
    assert options[:connect_timeout] == 10_000
    # D-240: no PGCHANNELBINDING, as before an upgrade, requires channel binding.
    assert options[:channel_binding] == :require
  end

  # D-240: the grants and reclaim Jobs' connection (Grants.connection/1), pointed at the impostor
  # of Ehos.FakePostgres with the variables Ehos.Operator.Binding sets. At require it sends no
  # password; at prefer the impostor gets it, so the refusal comes from PGCHANNELBINDING.
  describe "the grants and reclaim Jobs' connection, against an impostor database" do
    @describetag :tmp_dir
    @describetag :capture_log
    @describetag evidence: "D-240"

    test "sends no password at require to a server that asks for it in clear", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert impostor_received(server, dir, "require") == [impostor_startup(), :terminate]
    end

    test "sends no password when PGCHANNELBINDING is not set", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:md5)

      assert impostor_received(server, dir, nil) == [impostor_startup(), :terminate]
    end

    test "ends the session at require with a server that offers no channel binding", %{
      tmp_dir: dir
    } do
      server = Ehos.FakePostgres.start!(:scram)

      assert impostor_received(server, dir, "require") == [impostor_startup(), :terminate]
    end

    test "sends the password at prefer to a server that asks for it in clear", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert impostor_received(server, dir, "prefer") ==
               [impostor_startup(), {:password, "the-owner-password"}]
    end

    test "refuses a PGCHANNELBINDING it does not know, by the variable's name" do
      assert_raise ArgumentError, ~r/\APGCHANNELBINDING is not require, prefer or disable/, fn ->
        Grants.connection(%{
          "PGHOST" => "localhost",
          "PGDATABASE" => "apps",
          "PGUSER" => "ehos_ledger_production_owner",
          "PGPASSWORD" => "the-owner-password",
          "PGSSLROOTCERT" => "/etc/ehos/data-ca/ca.crt",
          "PGCHANNELBINDING" => "always"
        })
      end
    end
  end

  test "the Job reads its variables through JobEnvironment, and stops before connecting without PGHOST" do
    mock_variables(%{})

    assert_raise ArgumentError, "the job's environment lacks PGHOST", &Grants.run/0
  end

  # #1400: the Job's log keeps what it raises.
  test "a variable missing is named without the other variables' values" do
    error =
      assert_raise ArgumentError, fn ->
        Grants.connection(%{
          "PGHOST" => "shared-rw.ehos-data.svc",
          "PGDATABASE" => "apps",
          "PGUSER" => "ehos_ledger_production_owner",
          "PGPASSWORD" => "the-owner-password"
        })
      end

    assert Exception.message(error) == "the job's environment lacks PGSSLROOTCERT"
  end

  describe "the grants Job" do
    # Outside the sandbox, as the Job connects: the test database has no TLS, so the connection
    # the Job would make is changed only in that, and in its channel binding, which needs TLS.
    @describetag :tmp_dir
    test "grants, in one transaction, with the connection the Job's variables describe" do
      suffix = System.unique_integer([:positive])
      schema = "grants_run_#{suffix}"

      config =
        Ehos.Repo.config()
        |> Keyword.take([:hostname, :port, :database, :username, :password])

      {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

        for sql <- [
              "DROP SCHEMA IF EXISTS #{schema} CASCADE",
              # The owner's default privileges in every schema (D-116).
              "DROP OWNED BY #{schema}_owner",
              "DROP ROLE IF EXISTS #{schema}_app",
              "DROP ROLE IF EXISTS #{schema}_read",
              "DROP ROLE IF EXISTS #{schema}_write",
              "DROP ROLE IF EXISTS #{schema}_owner"
            ],
            do: Postgrex.query!(admin, sql, [])
      end)

      password = Base.url_encode64(:crypto.strong_rand_bytes(18))

      # The Job grants to the instance's ehos_sessions (D-116), which the server keeps for every
      # test that runs it: a role is the server's, not a database's.
      Postgrex.query!(
        admin,
        "DO $$ BEGIN CREATE ROLE ehos_sessions NOLOGIN; " <>
          "EXCEPTION WHEN duplicate_object OR unique_violation THEN NULL; END $$",
        []
      )

      for sql <- [
            "CREATE ROLE #{schema}_owner LOGIN PASSWORD '#{password}'",
            "CREATE ROLE #{schema}_app NOLOGIN",
            "CREATE ROLE #{schema}_read NOLOGIN",
            "CREATE ROLE #{schema}_write NOLOGIN",
            "CREATE SCHEMA #{schema} AUTHORIZATION #{schema}_owner"
          ],
          do: Postgrex.query!(admin, sql, [])

      env = %{
        "PGHOST" => config[:hostname],
        "PGPORT" => Integer.to_string(config[:port] || 5432),
        "PGDATABASE" => config[:database],
        # As the Job connects: the schema's owner, which changes only its own settings.
        "PGUSER" => "#{schema}_owner",
        "PGPASSWORD" => password,
        "PGSSLROOTCERT" => "/nonexistent/ca.crt",
        "EHOS_SCHEMA" => schema,
        "EHOS_RUNTIME_ROLE" => "#{schema}_app"
      }

      test = self()

      connect = fn options ->
        send(test, {:options, options})
        Postgrex.start_link(Keyword.merge(options, ssl: false, channel_binding: :disable))
      end

      output = ExUnit.CaptureIO.capture_io(fn -> assert Grants.run(env, connect) == :ok end)

      assert output =~
               "Granted #{schema}_app and the read and write groups their privileges in #{schema}."

      assert_received {:options, options}
      assert options[:ssl] == [cacertfile: "/nonexistent/ca.crt"]
      assert options[:channel_binding] == :require

      for role <- ["#{schema}_app", "#{schema}_read", "#{schema}_write"] do
        assert %{rows: [[true]]} =
                 Postgrex.query!(
                   admin,
                   "SELECT has_schema_privilege('#{role}', '#{schema}', 'USAGE')",
                   []
                 )
      end
    end

    # #3085: on a busy node the first connection (TLS, SCRAM) can take seconds. DBConnection's
    # queue drops a request still waiting at its third poll, 4 to 6 s by default, though the
    # connection would come: the Job's first query waits for it, up to the call's own timeout.
    test "its first query waits for a first connection slower than DBConnection's queue" do
      config =
        Ehos.Repo.config()
        |> Keyword.take([:hostname, :port, :database, :username, :password])

      env = %{
        "PGHOST" => config[:hostname],
        "PGPORT" => Integer.to_string(config[:port] || 5432),
        "PGDATABASE" => config[:database],
        "PGUSER" => config[:username],
        "PGPASSWORD" => config[:password] || "",
        "PGSSLROOTCERT" => "/nonexistent/ca.crt"
      }

      slow = fn options ->
        Process.sleep(7_000)
        options
      end

      {:ok, conn} =
        env
        |> Grants.connection()
        |> Keyword.merge(ssl: false, channel_binding: :disable, configure: slow)
        |> Postgrex.start_link()

      assert {:ok, :ok} =
               Postgrex.transaction(conn, fn _conn -> :ok end,
                 timeout: JobConnection.call_timeout()
               )
    end
  end

  # One connection with the Job's options, as Postgrex's pool opens it, with the impostor trusted
  # through the CA file the Job would mount.
  defp impostor_received(server, dir, channel_binding) do
    ca_file = Path.join(dir, "ca.crt")

    File.write!(
      ca_file,
      :public_key.pem_encode(Enum.map(server.cacerts, &{:Certificate, &1, :not_encrypted}))
    )

    env =
      %{
        "PGHOST" => "localhost",
        "PGPORT" => Integer.to_string(server.port),
        "PGDATABASE" => "apps",
        "PGUSER" => "ehos_ledger_production_owner",
        "PGPASSWORD" => "the-owner-password",
        "PGSSLROOTCERT" => ca_file
      }
      |> with_channel_binding(channel_binding)

    assert {:error, _refused} =
             Postgrex.Protocol.connect([types: Postgrex.DefaultTypes] ++ Grants.connection(env))

    assert_receive {Ehos.FakePostgres, :connection, received}, 5_000
    received
  end

  defp with_channel_binding(env, nil), do: env
  defp with_channel_binding(env, value), do: Map.put(env, "PGCHANNELBINDING", value)

  defp impostor_startup,
    do: {:startup, %{"user" => "ehos_ledger_production_owner", "database" => "apps"}}

  defp mock_variables(variables),
    do: expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)
end

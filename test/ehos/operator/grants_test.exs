defmodule Ehos.Operator.GrantsTest do
  # D-54: the grants CloudNativePG does not manage, run as the schema's owner. Checked against the
  # test database's PostgreSQL, inside the sandbox's transaction, so the roles and the schema it
  # makes are rolled back with it.
  use Ehos.DataCase, async: true

  import Hammox

  alias Ehos.Operator.Grants

  @moduletag evidence: "D-54"

  doctest Grants
  doctest Ehos.Operator.JobEnvironment

  setup :verify_on_exit!

  setup do
    suffix = System.unique_integer([:positive])
    schema = "grants_test_#{suffix}"
    owner = "#{schema}_owner"
    runtime = "#{schema}_app"

    # The instance's ehos_sessions (D-171), a role of the test's own: a role's name is the server's.
    sessions = "#{schema}_sessions"

    for sql <- [
          "CREATE ROLE #{owner} NOLOGIN",
          "CREATE ROLE #{runtime} NOLOGIN",
          "CREATE ROLE #{sessions} NOLOGIN CREATEROLE",
          "CREATE SCHEMA #{schema} AUTHORIZATION #{owner}",
          # A table and a routine the owner created before the grants, as a first migration might.
          "SET LOCAL ROLE #{owner}",
          "CREATE TABLE #{schema}.before (id bigserial PRIMARY KEY)",
          "CREATE FUNCTION #{schema}.before_f() RETURNS int LANGUAGE sql AS 'SELECT 1'"
        ] do
      Repo.query!(sql)
    end

    %{schema: schema, owner: owner, runtime: runtime, sessions: sessions}
  end

  defp granted(%{schema: schema, owner: owner, runtime: runtime, sessions: sessions}) do
    for statement <- Grants.statements(schema, owner, runtime, sessions),
        do: Repo.query!(statement)
  end

  defp privilege?(sql), do: match?(%{rows: [[true]]}, Repo.query!(sql))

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
    # the Job would make is changed only in that.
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
        Postgrex.start_link(Keyword.put(options, :ssl, false))
      end

      output = ExUnit.CaptureIO.capture_io(fn -> assert Grants.run(env, connect) == :ok end)

      assert output =~ "Granted #{schema}_app its privileges in #{schema}."
      assert_received {:options, options}
      assert options[:ssl] == [cacertfile: "/nonexistent/ca.crt"]

      assert %{rows: [[true]]} =
               Postgrex.query!(
                 admin,
                 "SELECT has_schema_privilege('#{schema}_app', '#{schema}', 'USAGE')",
                 []
               )
    end
  end

  defp mock_variables(variables),
    do: expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)
end

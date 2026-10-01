defmodule Ehos.Operator.GrantsTest do
  # D-54: the grants CloudNativePG does not manage, run as the schema's owner. Checked against the
  # test database's PostgreSQL, inside the sandbox's transaction, so the roles and the schema it
  # makes are rolled back with it.
  use Ehos.DataCase, async: true

  alias Ehos.Operator.Grants

  @moduletag evidence: "D-54"

  doctest Grants

  setup do
    suffix = System.unique_integer([:positive])
    schema = "grants_test_#{suffix}"
    owner = "#{schema}_owner"
    runtime = "#{schema}_app"

    for sql <- [
          "CREATE ROLE #{owner} NOLOGIN",
          "CREATE ROLE #{runtime} NOLOGIN",
          "CREATE SCHEMA #{schema} AUTHORIZATION #{owner}",
          # A table the owner created before the grants, as a first migration might.
          "SET LOCAL ROLE #{owner}",
          "CREATE TABLE #{schema}.before (id bigserial PRIMARY KEY)"
        ] do
      Repo.query!(sql)
    end

    %{schema: schema, owner: owner, runtime: runtime}
  end

  defp privilege?(sql), do: match?(%{rows: [[true]]}, Repo.query!(sql))

  test "the runtime role may use the schema, and read and write every table, before and after",
       %{schema: schema, owner: owner, runtime: runtime} do
    for statement <- Grants.statements(schema, owner, runtime), do: Repo.query!(statement)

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

  test "runs again with the same result", %{schema: schema, owner: owner, runtime: runtime} do
    for _twice <- 1..2,
        statement <- Grants.statements(schema, owner, runtime),
        do: Repo.query!(statement)

    Repo.query!("RESET ROLE")
    assert privilege?("SELECT has_table_privilege('#{runtime}', '#{schema}.before', 'SELECT')")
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

  describe "run/2" do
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
              "DROP ROLE IF EXISTS #{schema}_app",
              "DROP ROLE IF EXISTS #{schema}_owner"
            ],
            do: Postgrex.query!(admin, sql, [])
      end)

      password = Base.url_encode64(:crypto.strong_rand_bytes(18))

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
end

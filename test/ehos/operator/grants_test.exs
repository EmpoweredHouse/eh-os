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
    assert_raise ArgumentError, fn -> Grants.statements(~s|x"; DROP|, "o", "a") end
    assert_raise ArgumentError, fn -> Grants.statements("s", "Owner", "a") end
  end

  test "connects with TLS verified against the data CA's copy, and waits a bounded time" do
    options =
      Grants.connection(%{
        "PGHOST" => "shared-rw.ehos-data.svc",
        "PGDATABASE" => "apps",
        "PGUSER" => "ledger_production_owner",
        "PGPASSWORD" => "not-a-password",
        "PGSSLROOTCERT" => "/etc/ehos/data-ca/ca.crt"
      })

    assert options[:ssl] == [cacertfile: "/etc/ehos/data-ca/ca.crt"]
    assert options[:hostname] == "shared-rw.ehos-data.svc"
    assert options[:port] == 5432
    assert options[:connect_timeout] == 10_000
  end
end

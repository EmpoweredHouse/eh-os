defmodule Ehos.Operator.ReclaimTest do
  # D-100: an ephemeral environment's schema dropped with everything in it, as its owner, by the
  # reclaim Job. Run outside the sandbox, as the Job connects; the test database has no TLS, so
  # the connection the Job would make is changed only in that, and in its channel binding, which
  # needs TLS.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Operator.Reclaim

  @moduletag evidence: "D-100"

  doctest Reclaim

  setup :verify_on_exit!

  test "run/0 reads the Job's variables through JobEnvironment, and stops before connecting without PGHOST" do
    mock_variables(%{})

    assert_raise ArgumentError, "the job's environment lacks PGHOST", &Reclaim.run/0
  end

  test "only the schema's own owner drops it" do
    for {schema, owner} <- [
          {"ehos_a_x", "ehos_b_x_owner"},
          {"ehos_a_x", "postgres"},
          {"ehos_a_x; drop", "ehos_a_x; drop_owner"}
        ] do
      assert_raise ArgumentError, fn -> Reclaim.statements(schema, owner) end
    end
  end

  test "drops the schema and its tables, as its owner, leaves the role droppable, and is safe to run again" do
    schema = "reclaim_run_#{System.unique_integer([:positive])}"
    owner = "#{schema}_owner"

    config =
      Ehos.Repo.config()
      |> Keyword.take([:hostname, :port, :database, :username, :password])

    {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

    on_exit(fn ->
      {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

      for sql <- ["DROP SCHEMA IF EXISTS #{schema} CASCADE", "DROP ROLE IF EXISTS #{owner}"],
          do: Postgrex.query!(admin, sql, [])
    end)

    password = Base.url_encode64(:crypto.strong_rand_bytes(18))

    for sql <- [
          "CREATE ROLE #{owner} LOGIN PASSWORD '#{password}'",
          "CREATE SCHEMA #{schema} AUTHORIZATION #{owner}",
          "SET ROLE #{owner}",
          "CREATE TABLE #{schema}.entries (id int)",
          # What the grants set in every schema (D-116), which the schema does not take with it.
          "ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC",
          "RESET ROLE"
        ],
        do: Postgrex.query!(admin, sql, [])

    env = %{
      "PGHOST" => config[:hostname],
      "PGPORT" => Integer.to_string(config[:port] || 5432),
      "PGDATABASE" => config[:database],
      "PGUSER" => owner,
      "PGPASSWORD" => password,
      "PGSSLROOTCERT" => "/nonexistent/ca.crt",
      "EHOS_SCHEMA" => schema
    }

    test = self()

    connect = fn options ->
      send(test, {:options, options})
      Postgrex.start_link(Keyword.merge(options, ssl: false, channel_binding: :disable))
    end

    for _again <- 1..2 do
      output = ExUnit.CaptureIO.capture_io(fn -> assert Reclaim.run(env, connect) == :ok end)
      assert output =~ "Dropped the schema #{schema}"
    end

    # D-240: with no PGCHANNELBINDING, as on a data instance, the Job requires channel binding.
    assert_received {:options, options}
    assert options[:channel_binding] == :require

    assert %{rows: [[0]]} =
             Postgrex.query!(admin, "SELECT count(*) FROM pg_namespace WHERE nspname = $1", [
               schema
             ])

    # So CloudNativePG can drop the role once its object is deleted.
    assert %{rows: [[0]]} =
             Postgrex.query!(
               admin,
               "SELECT count(*) FROM pg_default_acl JOIN pg_roles r ON defaclrole = r.oid " <>
                 "WHERE r.rolname = $1",
               [owner]
             )

    Postgrex.query!(admin, "DROP ROLE #{owner}", [])
  end

  defp mock_variables(variables),
    do: expect(Ehos.Operator.JobEnvironmentMock, :variables, fn -> variables end)
end

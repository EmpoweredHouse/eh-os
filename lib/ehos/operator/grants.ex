defmodule Ehos.Operator.Grants do
  @moduledoc """
  Runs the grants CloudNativePG does not manage (D-54), from the grants Job in an environment's
  namespace, connected as the schema's owner role, which may grant on its own schema, so nothing
  needs the superuser:

    * `USAGE` on the schema for the runtime role;
    * default privileges for the owner's future tables (`SELECT`, `INSERT`, `UPDATE`, `DELETE`)
      and sequences (`USAGE`, `SELECT`), so a table the first migration creates is the runtime
      role's to use;
    * the same privileges on what exists already, so a table created before them is too;
    * for the schema's two group roles, `<schema>_read` and `<schema>_write`, of which a session's
      role is made a member (D-171): `USAGE` on the schema and `SELECT` on its tables and
      sequences to both, and `INSERT`, `UPDATE`, `DELETE` on its tables and `USAGE` on its
      sequences to the write group, by default and on what exists. Neither is given `EXECUTE`
      on a routine, nor anything it may grant on;
    * where the managing role `ehos_sessions` exists, what a version from 0.24.0 to 0.28.0 granted
      it on the schema taken back, on what exists and by default, with what it granted on from
      them (`CASCADE`), so nothing of the schema keeps the role from being dropped (D-171);
    * `EXECUTE` on the schema's routines taken from `PUBLIC`, on what exists and through the
      owner's own default privileges, which a schema's cannot take away, and given to the runtime
      role, so no role but it calls a routine the migrations made;
    * the owner's `search_path`, its schema, so its migrations create nothing elsewhere.

  Every statement runs in one transaction, and is safe to run again. The connection verifies the
  server's certificate against the data CA's copy, and binds the login to the TLS channel as
  `PGCHANNELBINDING` says: `require` on a data instance, the entry's value on a database outside
  the installation (D-240).

      $ bin/ehos eval "Ehos.Operator.Grants.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`,
  `PGSSLROOTCERT` and `PGCHANNELBINDING`, and `EHOS_SCHEMA` and `EHOS_RUNTIME_ROLE`, which
  `Ehos.Operator.Binding` sets, through `Ehos.Operator.JobEnvironment`.
  """

  alias Ehos.Operator.Binding
  alias Ehos.Operator.JobEnvironment

  # Names the binding derives and the definition checks; quoted all the same.
  @identifier ~r/\A[a-z][a-z0-9_]{0,62}\z/

  @doc "Runs the grants from the environment's variables, and raises when any fails."
  @spec run() :: :ok
  def run, do: run(JobEnvironment.current().variables(), &Postgrex.start_link/1)

  @doc false
  # `env` as JobEnvironment.variables/0 returns it, and how to connect with connection/1's options.
  @spec run(%{String.t() => String.t()}, (keyword() -> GenServer.on_start())) :: :ok
  def run(env, connect) do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    {:ok, conn} = connect.(connection(env))

    statements =
      statements(
        JobEnvironment.fetch!(env, "EHOS_SCHEMA"),
        JobEnvironment.fetch!(env, "PGUSER"),
        JobEnvironment.fetch!(env, "EHOS_RUNTIME_ROLE")
      )

    {:ok, :ok} =
      Postgrex.transaction(conn, fn conn ->
        Enum.each(statements, &Postgrex.query!(conn, &1, []))
        :ok
      end)

    IO.puts(
      "Granted #{env["EHOS_RUNTIME_ROLE"]} and the read and write groups their privileges in " <>
        "#{env["EHOS_SCHEMA"]}."
    )

    :ok
  end

  @doc """
  Postgrex's options from libpq's variables: TLS verified against `PGSSLROOTCERT`, the server's
  name checked, the channel binding from `PGCHANNELBINDING` (`Ehos.ChannelBinding`), `require`
  when it is not set, and a bounded wait, for which the first query waits for the first
  connection. Raises `ArgumentError`, naming only the variable, for a
  channel binding that is not `require`, `prefer` or `disable`.
  """
  @spec connection(%{String.t() => String.t()}) :: keyword()
  def connection(env) do
    host = JobEnvironment.fetch!(env, "PGHOST")

    [
      hostname: host,
      port: env |> Map.get("PGPORT", "5432") |> String.to_integer(),
      database: JobEnvironment.fetch!(env, "PGDATABASE"),
      username: JobEnvironment.fetch!(env, "PGUSER"),
      password: JobEnvironment.fetch!(env, "PGPASSWORD"),
      # Postgrex adds verify_peer and the host name check for a CA file (Ehos.Repo.TLS).
      ssl: [cacertfile: JobEnvironment.fetch!(env, "PGSSLROOTCERT")],
      channel_binding: Ehos.ChannelBinding.from_env!(env, "PGCHANNELBINDING"),
      connect_timeout: 10_000,
      timeout: 30_000,
      pool_size: 1,
      backoff_type: :stop,
      # #3085: the first query waits for the first connection, slow on a busy node. DBConnection
      # drops a request only after two queue intervals, so at the call's timeout that bounds it.
      queue_target: 30_000,
      queue_interval: 30_000
    ]
  end

  @doc """
  The statements, for `schema`, its `owner` and its `runtime` role, its two group roles, which
  are named for the schema, and the instance's managing role, `ehos_sessions`, whose privileges
  are taken back (D-171), which a test names a role of its own for.

      iex> Ehos.Operator.Grants.statements("ehos_ledger_production", "ehos_ledger_production_owner", "ehos_ledger_production_app") |> hd()
      ~s|GRANT USAGE ON SCHEMA "ehos_ledger_production" TO "ehos_ledger_production_app"|
  """
  @spec statements(String.t(), String.t(), String.t(), String.t()) :: [String.t()]
  def statements(schema, owner, runtime, sessions \\ Binding.sessions_role_name()) do
    # The Job changes its own role's settings: it must be the schema's owner, and grant to that
    # schema's runtime role, never to or for a role the binding did not make.
    if owner != schema <> "_owner" or runtime != schema <> "_app" do
      raise ArgumentError,
            "#{inspect(owner)} and #{inspect(runtime)} are not the schema #{inspect(schema)}'s roles"
    end

    sessions_name = sessions

    [schema, owner, runtime, read, write, sessions] =
      Enum.map(
        [schema, owner, runtime, schema <> "_read", schema <> "_write", sessions],
        &quoted!/1
      )

    privileges(schema, owner, runtime) ++
      groups(schema, owner, read, write) ++
      [
        revoked(schema, owner, sessions, sessions_name),
        # PostgreSQL grants EXECUTE to PUBLIC on every new routine, which a schema's default
        # privileges cannot take away: the owner's own, in every schema, do.
        "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} REVOKE EXECUTE ON ROUTINES FROM PUBLIC",
        "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
          "GRANT EXECUTE ON ROUTINES TO #{runtime}",
        "REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA #{schema} FROM PUBLIC",
        "GRANT EXECUTE ON ALL ROUTINES IN SCHEMA #{schema} TO #{runtime}",
        "ALTER ROLE #{owner} SET search_path = #{schema}"
      ]
  end

  # The runtime role's privileges, by default and on what exists.
  defp privileges(schema, owner, runtime) do
    [
      "GRANT USAGE ON SCHEMA #{schema} TO #{runtime}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{runtime}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT USAGE, SELECT ON SEQUENCES TO #{runtime}",
      "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA #{schema} TO #{runtime}",
      "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA #{schema} TO #{runtime}"
    ]
  end

  # D-171: what a session's role holds through its group, by default and on what exists. Nothing
  # WITH GRANT OPTION, so a session gives nothing on; no EXECUTE (D-191).
  defp groups(schema, owner, read, write) do
    default = "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} GRANT"

    [
      "GRANT USAGE ON SCHEMA #{schema} TO #{read}, #{write}",
      "#{default} SELECT ON TABLES TO #{read}, #{write}",
      "#{default} SELECT ON SEQUENCES TO #{read}, #{write}",
      "#{default} INSERT, UPDATE, DELETE ON TABLES TO #{write}",
      "#{default} USAGE ON SEQUENCES TO #{write}",
      "GRANT SELECT ON ALL TABLES IN SCHEMA #{schema} TO #{read}, #{write}",
      "GRANT SELECT ON ALL SEQUENCES IN SCHEMA #{schema} TO #{read}, #{write}",
      "GRANT INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA #{schema} TO #{write}",
      "GRANT USAGE ON ALL SEQUENCES IN SCHEMA #{schema} TO #{write}"
    ]
  end

  # D-171: what step 2's grants gave the managing role, taken back where it exists: one block, so
  # an instance where it was never made, or is already dropped, runs nothing. The owner granted
  # it, so the owner may revoke it; CASCADE takes with it what the role granted on to others.
  defp revoked(schema, owner, sessions, sessions_name) do
    """
    DO $$
    BEGIN
      IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '#{sessions_name}') THEN
        REVOKE ALL ON SCHEMA #{schema} FROM #{sessions} CASCADE;
        REVOKE ALL ON ALL TABLES IN SCHEMA #{schema} FROM #{sessions} CASCADE;
        REVOKE ALL ON ALL SEQUENCES IN SCHEMA #{schema} FROM #{sessions} CASCADE;
        ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema}
          REVOKE ALL ON TABLES FROM #{sessions} CASCADE;
        ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema}
          REVOKE ALL ON SEQUENCES FROM #{sessions} CASCADE;
      END IF;
    END
    $$\
    """
  end

  defp quoted!(name) do
    if name =~ @identifier,
      do: ~s|"#{name}"|,
      else: raise(ArgumentError, "#{inspect(name)} is not a name the binding derives")
  end
end

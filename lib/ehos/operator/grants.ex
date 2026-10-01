defmodule Ehos.Operator.Grants do
  @moduledoc """
  The grants CloudNativePG does not manage (D-54), run by the grants Job in an environment's
  namespace, connected as the schema's owner role, which may grant on its own schema, so nothing
  needs the superuser:

    * `USAGE` on the schema for the runtime role;
    * default privileges for the owner's future tables (`SELECT`, `INSERT`, `UPDATE`, `DELETE`)
      and sequences (`USAGE`, `SELECT`), so a table the first migration creates is the runtime
      role's to use;
    * the same privileges on what exists already, so a table created before them is too;
    * the owner's `search_path`, its schema, so its migrations create nothing elsewhere.

  Every statement runs in one transaction, and is safe to run again. The connection verifies the
  server's certificate against the data CA's copy (D-59); it has no channel binding, which
  Postgrex does not offer (D-61).

      $ bin/ehos eval "Ehos.Operator.Grants.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` and
  `PGSSLROOTCERT`, and `EHOS_SCHEMA` and `EHOS_RUNTIME_ROLE`, which `Ehos.Operator.Binding` sets.
  """

  # Names the binding derives and the definition checks; quoted all the same.
  @identifier ~r/\A[a-z][a-z0-9_]{0,62}\z/

  @doc "Runs the grants from the environment's variables, and raises when any fails."
  @spec run() :: :ok
  def run, do: run(System.get_env(), &Postgrex.start_link/1)

  @doc false
  # `env` as System.get_env/0 returns it, and how to connect with connection/1's options.
  @spec run(%{String.t() => String.t()}, (keyword() -> GenServer.on_start())) :: :ok
  def run(env, connect) do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    {:ok, conn} = connect.(connection(env))

    statements =
      statements(
        Map.fetch!(env, "EHOS_SCHEMA"),
        Map.fetch!(env, "PGUSER"),
        Map.fetch!(env, "EHOS_RUNTIME_ROLE")
      )

    {:ok, :ok} =
      Postgrex.transaction(conn, fn conn ->
        Enum.each(statements, &Postgrex.query!(conn, &1, []))
        :ok
      end)

    IO.puts("Granted #{env["EHOS_RUNTIME_ROLE"]} its privileges in #{env["EHOS_SCHEMA"]}.")
    :ok
  end

  @doc """
  Postgrex's options from libpq's variables: TLS verified against `PGSSLROOTCERT`, the server's
  name checked, and a bounded wait.
  """
  @spec connection(%{String.t() => String.t()}) :: keyword()
  def connection(env) do
    host = Map.fetch!(env, "PGHOST")

    [
      hostname: host,
      port: env |> Map.get("PGPORT", "5432") |> String.to_integer(),
      database: Map.fetch!(env, "PGDATABASE"),
      username: Map.fetch!(env, "PGUSER"),
      password: Map.fetch!(env, "PGPASSWORD"),
      # Postgrex adds verify_peer and the host name check for a CA file (Ehos.Repo.TLS).
      ssl: [cacertfile: Map.fetch!(env, "PGSSLROOTCERT")],
      connect_timeout: 10_000,
      timeout: 30_000,
      pool_size: 1,
      backoff_type: :stop
    ]
  end

  @doc """
  The statements, for `schema`, its `owner` and its `runtime` role.

      iex> Ehos.Operator.Grants.statements("ehos_ledger_production", "ehos_ledger_production_owner", "ehos_ledger_production_app") |> hd()
      ~s|GRANT USAGE ON SCHEMA "ehos_ledger_production" TO "ehos_ledger_production_app"|
  """
  @spec statements(String.t(), String.t(), String.t()) :: [String.t()]
  def statements(schema, owner, runtime) do
    # The Job changes its own role's settings: it must be the schema's owner, and grant to that
    # schema's runtime role, never to or for a role the binding did not make.
    if owner != schema <> "_owner" or runtime != schema <> "_app" do
      raise ArgumentError,
            "#{inspect(owner)} and #{inspect(runtime)} are not the schema #{inspect(schema)}'s roles"
    end

    [schema, owner, runtime] = Enum.map([schema, owner, runtime], &quoted!/1)

    [
      "GRANT USAGE ON SCHEMA #{schema} TO #{runtime}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{runtime}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT USAGE, SELECT ON SEQUENCES TO #{runtime}",
      "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA #{schema} TO #{runtime}",
      "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA #{schema} TO #{runtime}",
      "ALTER ROLE #{owner} SET search_path = #{schema}"
    ]
  end

  defp quoted!(name) do
    if name =~ @identifier,
      do: ~s|"#{name}"|,
      else: raise(ArgumentError, "#{inspect(name)} is not a name the binding derives")
  end
end

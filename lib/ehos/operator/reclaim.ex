defmodule Ehos.Operator.Reclaim do
  @moduledoc """
  Drops an ephemeral environment's schema with everything in it (D-100), run by the reclaim Job in
  the environment's namespace when its deployment, whose spec asks `data.reclaim: delete`, is
  deleted. It connects as the schema's owner role, which owns the schema and every table its
  migrations made, so dropping it needs no superuser, and can drop nothing that is not its own.
  The default privileges the grants gave in the schema go with it; the one they set in every
  schema, `EXECUTE` taken from `PUBLIC` (D-116), is set back, so nothing keeps CloudNativePG from
  dropping the owner role.

  It runs once the operator has checked that the environment is not a production one; the
  governance plane asks it only for an ephemeral one. The roles, their passwords and the schema's
  entry in the `apps` `Database` are the operator's to remove after it succeeds.

      $ bin/ehos eval "Ehos.Operator.Reclaim.run()"

  It reads the variables the grants Job reads (`Ehos.Operator.Grants`): libpq's, `PGCHANNELBINDING`
  among them, and `EHOS_SCHEMA`.
  Safe to run again: a schema already dropped is not there.
  """

  alias Ehos.Operator.Grants
  alias Ehos.Operator.JobConnection
  alias Ehos.Operator.JobEnvironment

  # Names the binding derives and the definition checks; quoted all the same.
  @identifier ~r/\A[a-z][a-z0-9_]{0,62}\z/

  @doc "Drops the schema from the environment's variables, and raises when it fails."
  @spec run() :: :ok
  def run, do: run(JobEnvironment.current().variables(), &Postgrex.start_link/1)

  @doc false
  # `env` as JobEnvironment.variables/0 returns it, and how to connect with
  # Grants.connection/1's options.
  @spec run(%{String.t() => String.t()}, (keyword() -> GenServer.on_start())) :: :ok
  def run(env, connect) do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    {:ok, conn} = connect.(Grants.connection(env))
    schema = JobEnvironment.fetch!(env, "EHOS_SCHEMA")

    {:ok, :ok} =
      Postgrex.transaction(
        conn,
        fn conn ->
          Enum.each(
            statements(schema, JobEnvironment.fetch!(env, "PGUSER")),
            &Postgrex.query!(conn, &1, [])
          )

          :ok
        end,
        timeout: JobConnection.call_timeout()
      )

    IO.puts("Dropped the schema #{schema} and everything in it.")
    :ok
  end

  @doc """
  The statements, for `schema` and its `owner`, who runs them.

      iex> Ehos.Operator.Reclaim.statements("ehos_ledger_pr_1", "ehos_ledger_pr_1_owner")
      [
        ~s|DROP SCHEMA IF EXISTS "ehos_ledger_pr_1" CASCADE|,
        ~s|ALTER DEFAULT PRIVILEGES FOR ROLE "ehos_ledger_pr_1_owner" GRANT EXECUTE ON ROUTINES TO PUBLIC|
      ]
  """
  @spec statements(String.t(), String.t()) :: [String.t()]
  def statements(schema, owner) do
    # Only the schema's own owner drops it: a Job given another role's variables refuses.
    if owner != schema <> "_owner" or not (schema =~ @identifier) do
      raise ArgumentError, "#{inspect(owner)} is not the schema #{inspect(schema)}'s owner"
    end

    [
      ~s|DROP SCHEMA IF EXISTS "#{schema}" CASCADE|,
      # Back to PostgreSQL's own default, which removes the owner's entry.
      ~s|ALTER DEFAULT PRIVILEGES FOR ROLE "#{owner}" GRANT EXECUTE ON ROUTINES TO PUBLIC|
    ]
  end
end

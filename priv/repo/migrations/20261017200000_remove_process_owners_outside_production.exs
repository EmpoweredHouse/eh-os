defmodule Ehos.Repo.Migrations.RemoveProcessOwnersOutsideProduction do
  use Ecto.Migration

  # D-105, #554: the process owner role is refused in an environment that is not production, where
  # it approved no promotion. A binding made there before the refusal is removed, each removal
  # recorded as the governance plane's own unbinding (D-39), with no capability since none was
  # asked, the binding, who made it and when, and why.
  #
  # Under role bindings' lock, as every change to them is (D-47, `Ehos.Authority.lock_bindings/1`:
  # "EHOS" in ASCII), and in one statement, so what is recorded is exactly what was removed.
  def up do
    execute("SELECT pg_advisory_xact_lock(1162366803)")

    execute("""
    WITH removed AS (
      DELETE FROM role_bindings b
      USING environments e
      WHERE e.id = b.environment_id AND b.role = 'ehos.process_owner' AND e.type <> 'production'
      RETURNING b.id, b.principal_id, b.role, b.application_id, b.environment_id, b.granted_by_id,
                b.inserted_at
    )
    INSERT INTO audit_events
      (id, via, action, outcome, application_id, environment_id, subject_id, details)
    SELECT gen_random_uuid(), 'governance', 'role_binding.unbind', 'allowed', application_id,
           environment_id, principal_id,
           jsonb_build_object(
             'binding_id', id, 'role', role, 'granted_by', granted_by_id,
             'granted_at', to_char(inserted_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
             'because', 'production_only'
           )
    FROM removed
    """)
  end

  # What was removed is refused now: it is not made again.
  def down, do: :ok
end

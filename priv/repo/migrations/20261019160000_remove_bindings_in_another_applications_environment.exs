defmodule Ehos.Repo.Migrations.RemoveBindingsInAnotherApplicationsEnvironment do
  use Ecto.Migration

  # D-98, #654: an ephemeral environment holds only its own application, so a binding for another
  # application in it means nothing, and is refused since. One made there before the refusal is
  # removed, each removal recorded as the governance plane's own unbinding (D-39), with no
  # capability since none was asked, the binding, who made it and when, and why.
  #
  # Under role bindings' lock, as every change to them is (D-47, `Ehos.Authority.lock_bindings/1`:
  # "EHOS" in ASCII), and in one statement, so what is recorded is exactly what was removed.
  def up do
    execute("SELECT pg_advisory_xact_lock(1162366803)")

    execute("""
    WITH removed AS (
      DELETE FROM role_bindings b
      USING environments e
      WHERE e.id = b.environment_id AND e.application_id IS NOT NULL
        AND e.application_id <> b.application_id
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
             'because', 'not_its_environment'
           )
    FROM removed
    """)
  end

  # What was removed is refused now: it is not made again.
  def down, do: :ok
end

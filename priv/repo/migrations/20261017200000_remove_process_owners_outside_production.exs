defmodule Ehos.Repo.Migrations.RemoveProcessOwnersOutsideProduction do
  use Ecto.Migration

  # D-105, #554: the process owner role is refused in an environment that is not production,
  # where it approves nothing. A binding made there before the refusal is removed, each removal
  # recorded as the governance plane's own unbinding (D-39), with the binding and why, so the
  # person who made it can find what became of it.
  @outside_production """
  FROM role_bindings b
  JOIN environments e ON e.id = b.environment_id
  WHERE b.role = 'ehos.process_owner' AND e.type <> 'production'
  """

  def up do
    execute("""
    INSERT INTO audit_events
      (id, via, action, capability, outcome, application_id, environment_id, subject_id, details)
    SELECT gen_random_uuid(), 'governance', 'role_binding.unbind', 'ehos.role_binding.manage',
           'allowed', b.application_id, b.environment_id, b.principal_id,
           jsonb_build_object('binding_id', b.id, 'role', b.role, 'because', 'production_only')
    #{@outside_production}
    """)

    execute("""
    DELETE FROM role_bindings
    WHERE id IN (SELECT b.id #{@outside_production})
    """)
  end

  # What was removed approved nothing, and is refused now: it is not made again.
  def down, do: :ok
end

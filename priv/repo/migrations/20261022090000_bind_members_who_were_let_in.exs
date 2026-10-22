defmodule Ehos.Repo.Migrations.BindMembersWhoWereLetIn do
  use Ecto.Migration

  # D-131: opening the console needs `ehos.console.use`, which `ehos.member` holds and an invitation
  # binds from now on. Everyone already on the installation is bound it, as if invited, except the
  # people a process brought in through an application (D-112). The audit record is the only place
  # that says how a person came in: they are those an allowed grant names and no allowed invitation
  # does. Each binding is recorded as the release's (D-39), naming no actor, as the release
  # command's invitation is.
  #
  # The invitations are read first, into a table of this transaction: a scan of the whole record,
  # which nothing waiting on the bindings' lock should wait for. Then, under that lock, as every
  # change to bindings is (D-47, `Ehos.Authority.lock_bindings/1`: "EHOS" in ASCII), the grants,
  # through their index (20261021150000), and the bindings, in one statement, so what is recorded
  # is exactly what was bound. Someone a grant names after the invitations were read is left out
  # unless an invitation read then names them, and so is someone a grant brought in whom an older
  # EHOS still running invites meanwhile, or after: a binding puts either right.
  def up do
    execute("DROP TABLE IF EXISTS pg_temp.d131_invited")

    execute("""
    CREATE TEMPORARY TABLE d131_invited ON COMMIT DROP AS
    SELECT DISTINCT subject_id FROM audit_events
    WHERE action = 'person.invite' AND outcome = 'allowed' AND subject_id IS NOT NULL
    """)

    execute("SELECT pg_advisory_xact_lock(1162366803)")

    execute("""
    WITH granted AS (
      SELECT DISTINCT subject_id FROM audit_events
      WHERE action = 'role_binding.grant' AND outcome = 'allowed' AND subject_id IS NOT NULL
    ),
    bound AS (
      INSERT INTO role_bindings (id, principal_id, role, inserted_at)
      SELECT gen_random_uuid(), p.id, 'ehos.member', date_trunc('second', now() AT TIME ZONE 'UTC')
      FROM people p
      WHERE NOT (p.id IN (SELECT subject_id FROM granted)
                 AND p.id NOT IN (SELECT subject_id FROM d131_invited))
        AND NOT EXISTS (
          SELECT 1 FROM role_bindings b
          WHERE b.principal_id = p.id AND b.role = 'ehos.member' AND b.application_id IS NULL
        )
      RETURNING id, principal_id
    )
    INSERT INTO audit_events (id, via, action, outcome, subject_id, details)
    SELECT gen_random_uuid(), 'release', 'role_binding.bind', 'allowed', principal_id,
           jsonb_build_object('binding_id', id, 'role', 'ehos.member', 'because', 'let_in')
    FROM bound
    """)
  end

  # Taking the console from everyone is not a rollback: an older EHOS ignores the role.
  def down, do: :ok
end

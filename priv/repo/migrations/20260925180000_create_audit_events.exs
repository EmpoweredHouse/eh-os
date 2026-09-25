defmodule Ehos.Repo.Migrations.CreateAuditEvents do
  use Ecto.Migration

  @role "ehos_app"

  def up do
    # D-39: every decision the platform makes, allowed or refused. Rows are only ever added.
    create table(:audit_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :occurred_at, :utc_datetime_usec, null: false, default: fragment("clock_timestamp()")
      add :actor_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :via, :string, null: false
      add :action, :string, null: false
      add :capability, :string
      add :outcome, :string, null: false
      add :reason, :string
      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict)
      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict)
      add :subject_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :details, :map, null: false, default: %{}
    end

    create constraint(:audit_events, :via_is_known, check: "via IN ('console', 'release', 'api')")

    create constraint(:audit_events, :outcome_is_known,
             check: "outcome IN ('allowed', 'refused')"
           )

    # A refusal says why; an allowed decision needs no reason.
    create constraint(:audit_events, :refusal_has_a_reason,
             check: "(outcome = 'refused') = (reason IS NOT NULL)"
           )

    create constraint(:audit_events, :environment_needs_application,
             check: "environment_id IS NULL OR application_id IS NOT NULL"
           )

    create index(:audit_events, [:occurred_at])
    create index(:audit_events, [:application_id, :environment_id, :occurred_at])

    # The runtime role only adds and reads. The default privileges gave it UPDATE and DELETE.
    execute("REVOKE UPDATE, DELETE, TRUNCATE ON audit_events FROM #{@role}")

    # Even the owner cannot change a row by accident: that takes dropping this in a migration.
    execute("""
    CREATE FUNCTION audit_events_are_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'audit_events is append-only (D-39)' USING ERRCODE = 'restrict_violation';
    END
    $$
    """)

    execute("""
    CREATE TRIGGER audit_events_are_append_only
    BEFORE UPDATE OR DELETE ON audit_events
    FOR EACH ROW EXECUTE FUNCTION audit_events_are_append_only()
    """)

    execute("""
    CREATE TRIGGER audit_events_are_not_truncated
    BEFORE TRUNCATE ON audit_events
    FOR EACH STATEMENT EXECUTE FUNCTION audit_events_are_append_only()
    """)
  end

  def down do
    execute("DROP TABLE audit_events")
    execute("DROP FUNCTION audit_events_are_append_only()")
  end
end

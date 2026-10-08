defmodule Ehos.Repo.Migrations.CreateWorkloadsAndPeopleAgreements do
  use Ecto.Migration

  # D-81: an application's workload in an environment is a principal, so that what it reads is
  # recorded as its own; and a people manager's agreement that it may read the company's people.
  def up do
    drop constraint(:principals, :kind_is_known)

    create constraint(:principals, :kind_is_known,
             check: "kind IN ('person', 'agent', 'workload')"
           )

    # One per application × environment, by ids, so an environment made again under a removed
    # one's name is another workload. Its id is its principal's (D-37).
    create table(:workloads, primary_key: false) do
      add :id, references(:principals, type: :binary_id, on_delete: :restrict), primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:workloads, [:application_id, :environment_id])

    # One per application × environment while it holds; a withdrawal removes it, and the audit
    # record keeps who did either, and when.
    create table(:people_agreements, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :agreed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:people_agreements, [:application_id, :environment_id])
  end

  # Back to before D-81: the workloads' principals go with their table, unless the audit record
  # names one, as an agreement for it or a role refused to it does: the record is never cut, so the
  # rollback then stops and says so.
  def down do
    execute """
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1 FROM audit_events e JOIN principals p ON p.id IN (e.actor_id, e.subject_id)
        WHERE p.kind = 'workload'
      ) THEN
        RAISE EXCEPTION 'the audit record names a workload, so D-81 cannot be rolled back';
      END IF;
    END
    $$
    """

    drop table(:people_agreements)
    drop table(:workloads)
    execute "DELETE FROM principals WHERE kind = 'workload'"
    drop constraint(:principals, :kind_is_known)
    create constraint(:principals, :kind_is_known, check: "kind IN ('person', 'agent')")
  end
end

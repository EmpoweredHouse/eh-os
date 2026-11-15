defmodule Ehos.Repo.Migrations.CreateDataSessions do
  use Ecto.Migration

  # D-116, D-171: a person's database session, as the governance plane decided and recorded it.
  # It goes with its environment: the environment's removal ends its deployments, and with them
  # their sessions, first (D-171).
  def change do
    create table(:data_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:principals, type: :binary_id, on_delete: :restrict), null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :delete_all),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :delete_all),
        null: false

      add :resource_id, references(:resources, type: :binary_id, on_delete: :restrict),
        null: false

      add :level, :string, null: false
      add :role, :string, null: false
      # The SCRAM-SHA-256 verifier the person's client sent, never a password; removed at the end.
      add :verifier, :string
      add :public_key, :text, null: false
      add :opened_at, :utc_datetime_usec, null: false
      add :applied_at, :utc_datetime_usec
      add :expires_at, :utc_datetime_usec, null: false
      add :ended_at, :utc_datetime_usec
      add :end_reason, :string
      add :ended_by_id, references(:principals, type: :binary_id, on_delete: :restrict)
      # When its EhosSession was gone: until then it counts in its instance's share (D-149).
      add :gone_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:data_sessions, [:role])

    # D-116: one open database session per person on an application × environment.
    create unique_index(:data_sessions, [:person_id, :application_id, :environment_id],
             where: "ended_at IS NULL",
             name: :data_sessions_one_open_index
           )

    create index(:data_sessions, [:resource_id], where: "gone_at IS NULL")
    create index(:data_sessions, [:person_id, :opened_at])
    create index(:data_sessions, [:application_id, :environment_id], where: "ended_at IS NULL")

    create constraint(:data_sessions, :level_known, check: "level IN ('read', 'write')")

    create constraint(:data_sessions, :ended_with_reason,
             check: "(ended_at IS NULL) = (end_reason IS NULL)"
           )

    create constraint(:data_sessions, :verifier_until_ended,
             check: "ended_at IS NULL OR verifier IS NULL"
           )
  end
end

defmodule Ehos.Repo.Migrations.CreateServiceAgreements do
  use Ecto.Migration

  # D-175: a person who may deploy a utility service in an environment agrees that one application
  # there may call it. One per service × application × environment, by ids, as people_agreements
  # are (D-81); a withdrawal marks the row, so agreeing again gives it again, and the audit record
  # keeps who did what, and when.
  def change do
    create table(:service_agreements, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :service_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :agreed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :withdrawn_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:service_agreements, [:service_id, :application_id, :environment_id])
    create index(:service_agreements, [:application_id, :environment_id])
    create index(:service_agreements, [:environment_id])

    create constraint(:service_agreements, :service_is_not_its_own_caller,
             check: "service_id <> application_id"
           )
  end
end

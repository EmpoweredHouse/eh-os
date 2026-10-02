defmodule Ehos.Repo.Migrations.CreateSignInAgreements do
  use Ecto.Migration

  # D-64, D-70: application B's side agrees that the pages of application A's workload in an
  # environment may get credentials for B there. One row per client × application × environment
  # while it holds; a withdrawal removes it, and the audit record keeps who did either, and when.
  def change do
    create table(:sign_in_agreements, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :client_application_id,
          references(:applications, type: :binary_id, on_delete: :restrict),
          null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :agreed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # A client's agreements in an environment are what its resources are read from, per request.
    create unique_index(:sign_in_agreements, [
             :client_application_id,
             :environment_id,
             :application_id
           ])

    # An application's tab lists the agreements given for it there.
    create index(:sign_in_agreements, [:application_id, :environment_id])

    create constraint(:sign_in_agreements, :not_its_own,
             check: "client_application_id <> application_id"
           )
  end
end

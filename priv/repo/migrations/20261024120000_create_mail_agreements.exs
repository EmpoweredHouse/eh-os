defmodule Ehos.Repo.Migrations.CreateMailAgreements do
  use Ecto.Migration

  # D-140: someone who holds ehos.mail.manage agrees that an application's workload in an
  # environment may send mail, to the company's people (`internal`) or to any address as well
  # (`external`), with replies to the domains the agreement names. One per application × environment,
  # by ids, as people_agreements are (D-81); a withdrawal removes it, and the audit record keeps who
  # did what, and when.
  def change do
    create table(:mail_agreements, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :level, :text, null: false
      add :reply_domains, {:array, :text}, null: false, default: []

      add :agreed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:mail_agreements, [:application_id, :environment_id])

    create constraint(:mail_agreements, :level_is_known,
             check: "level IN ('internal', 'external')"
           )
  end
end

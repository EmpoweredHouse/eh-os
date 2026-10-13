defmodule Ehos.Repo.Migrations.AddOwnershipAndExpiryToEnvironments do
  use Ecto.Migration

  # D-98: an ephemeral environment belongs to one application, was made by someone from a template,
  # and expires; a production environment has none of these. An ephemeral environment made before
  # D-98 has no application, and keeps none: it is removed as it always was.
  def change do
    alter table(:environments) do
      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict)
      add :template_id, references(:environment_templates, type: :binary_id, on_delete: :restrict)
      add :created_by_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :expires_at, :utc_datetime
    end

    create constraint(:environments, :production_is_nobodys,
             check:
               "type <> 'production' OR (application_id IS NULL AND template_id IS NULL AND " <>
                 "created_by_id IS NULL AND expires_at IS NULL)"
           )

    create constraint(:environments, :owned_is_ephemeral_and_expires,
             check:
               "application_id IS NULL OR (type = 'ephemeral' AND template_id IS NOT NULL AND " <>
                 "expires_at IS NOT NULL)"
           )

    # The caps count an application's current ephemeral environments, and expiry finds those due.
    create index(:environments, [:application_id], where: "removed_at IS NULL")
    create index(:environments, [:expires_at], where: "removed_at IS NULL")
  end
end

defmodule Ehos.Repo.Migrations.AddInvitationTargetToPeopleTokens do
  use Ecto.Migration

  # D-163: an invitation made through an application holds, on its token's row, the application
  # environment it takes the person to; the link carries neither. A target removed since leaves the
  # invitation, which then takes them where they would go without one.
  def change do
    alter table(:people_tokens) do
      add :application_id, references(:applications, type: :binary_id, on_delete: :nilify_all)
      add :environment_id, references(:environments, type: :binary_id, on_delete: :nilify_all)
    end
  end
end

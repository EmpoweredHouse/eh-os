defmodule Ehos.Repo.Migrations.AddInvitationTargetToPeopleTokens do
  use Ecto.Migration

  # D-163: an invitation made through an application holds, on its token's row, the application
  # environment it takes the person to; the link carries neither. An environment removed since
  # serves no pages, so the person goes where they would without one; a row deleted outright, which
  # nothing does today, leaves the invitation without a target. Indexed where set, so such a
  # delete reads only the invitations, not every session's row.
  def change do
    alter table(:people_tokens) do
      add :application_id, references(:applications, type: :binary_id, on_delete: :nilify_all)
      add :environment_id, references(:environments, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:people_tokens, [:application_id], where: "application_id IS NOT NULL")
    create index(:people_tokens, [:environment_id], where: "environment_id IS NOT NULL")
  end
end

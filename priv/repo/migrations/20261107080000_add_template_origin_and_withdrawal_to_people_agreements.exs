defmodule Ehos.Repo.Migrations.AddTemplateOriginAndWithdrawalToPeopleAgreements do
  use Ecto.Migration

  # D-161, rule 6: an agreement an ephemeral environment got from its environment template keeps
  # the template as its origin, and a withdrawal marks the row instead of deleting it, so that a
  # later deployment reads that an agreement for the application was withdrawn there.
  def change do
    alter table(:people_agreements) do
      add :from_template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict)

      add :withdrawn_at, :utc_datetime_usec
    end

    create index(:people_agreements, [:from_template_id], where: "from_template_id IS NOT NULL")
  end
end

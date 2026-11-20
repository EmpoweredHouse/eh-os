defmodule Ehos.Repo.Migrations.AddTemplateOriginToDeploymentsAndServiceAgreements do
  use Ecto.Migration

  # D-188, rule 3: a utility service's copy in a pull request preview, and the service agreement
  # that lets the preview's application call it, keep the environment template whose service entry
  # made them, as a role binding made from a role entry does (D-161).
  def change do
    for table <- [:deployments, :service_agreements] do
      alter table(table) do
        add :from_template_id,
            references(:environment_templates, type: :binary_id, on_delete: :restrict)
      end

      create index(table, [:from_template_id], where: "from_template_id IS NOT NULL")
    end
  end
end

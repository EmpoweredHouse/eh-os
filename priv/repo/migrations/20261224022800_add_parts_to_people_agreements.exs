defmodule Ehos.Repo.Migrations.AddPartsToPeopleAgreements do
  use Ecto.Migration

  # D-259: a people agreement, given in an environment or held by an environment template, says
  # whose people the application lists, and whether it may ask what they may do in it. Every row
  # before this one is an agreement to read the whole company, with no check, and so is each one
  # inserted without the parts: the defaults say so.
  #
  # An EHOS that does not ship this migration reads a deployment that asks for less as one that
  # asks for the whole company. While the database holds the migration, it issues no credential
  # (`Ehos.Audit.NewerDatabase`), so a release put back does not open the company to it.
  def change do
    for table <- [:people_agreements, :environment_template_people_agreements] do
      alter table(table) do
        add :list, :text, null: false, default: "company"
        add :checks_capabilities, :boolean, null: false, default: false
      end

      create constraint(table, :"#{table}_list", check: "list IN ('company', 'application')")
    end
  end
end

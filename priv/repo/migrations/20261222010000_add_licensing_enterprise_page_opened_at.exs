defmodule Ehos.Repo.Migrations.AddLicensingEnterprisePageOpenedAt do
  use Ecto.Migration

  # #2750: when a person last opened the license server's page to ask for Enterprise, so the
  # installation reports every 15 minutes for the hour after it, and a request sent there shows
  # in the console without a click.
  def change do
    alter table(:licensing_enterprise_request) do
      add :page_opened_at, :bigint
    end
  end
end

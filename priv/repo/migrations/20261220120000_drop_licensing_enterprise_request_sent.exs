defmodule Ehos.Repo.Migrations.DropLicensingEnterpriseRequestSent do
  use Ecto.Migration

  # D-251, amended on 20 December 2026 (#2710): EHOS no longer sends the Enterprise request. A
  # person sends it on the license server's page, so EHOS keeps only the state the answer to a
  # report gives. What the last request sent asked with goes, its contact, a person's address,
  # included.
  def change do
    alter table(:licensing_enterprise_request) do
      remove :legal_name, :text
      remove :country, :text
      remove :contact, :text
      remove :sent_at, :bigint
      remove :result, :text
      remove :sent_request_id, :text

      remove :sent_by_id, references(:principals, type: :binary_id, on_delete: :nilify_all)
    end
  end
end

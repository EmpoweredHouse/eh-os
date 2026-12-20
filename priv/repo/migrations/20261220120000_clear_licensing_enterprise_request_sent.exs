defmodule Ehos.Repo.Migrations.ClearLicensingEnterpriseRequestSent do
  use Ecto.Migration

  # D-251, amended on 20 December 2026 (#2710): EHOS no longer sends the Enterprise request. A
  # person sends it on the license server's page, so EHOS keeps only the state the answer to a
  # report gives. What the last request sent asked with is cleared, its contact, a person's
  # address, included. The columns stay for one release: a pod of the release before still reads
  # them while an upgrade rolls out. A later release drops them.
  def up do
    execute """
    UPDATE licensing_enterprise_request
       SET legal_name = NULL, country = NULL, contact = NULL, sent_at = NULL, result = NULL,
           sent_request_id = NULL, sent_by_id = NULL
    """
  end

  # What was cleared is not kept anywhere, so nothing comes back.
  def down, do: :ok
end

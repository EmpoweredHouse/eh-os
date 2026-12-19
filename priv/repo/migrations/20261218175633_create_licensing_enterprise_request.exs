defmodule Ehos.Repo.Migrations.CreateLicensingEnterpriseRequest do
  use Ecto.Migration

  # D-251: the installation's Enterprise request. What an administrator last asked with, when, by
  # whom and how the call ended; and the state of the last request as the license server last said
  # it, in the answer to that call or to a report. One row.
  def change do
    create table(:licensing_enterprise_request, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      # The last request EHOS sent; none until an administrator asks.
      add :legal_name, :text
      add :country, :text
      add :contact, :text
      add :sent_at, :bigint
      add :result, :text
      # The request the server made of it, when it took it: what was asked names only that one.
      add :sent_request_id, :text
      add :sent_by_id, references(:principals, type: :binary_id, on_delete: :nilify_all)
      # The state of the last request, as the license server last said it; none if it said null.
      add :request_id, :text
      add :state, :text
      add :asked_at, :bigint
      add :decide_by, :bigint
      add :license_by, :bigint
      add :license, :text
      add :reason, :text
      # The time from which the state is known: when the last request's call ended, or when the
      # report whose answer last set it was sent. An answer to a report sent no later leaves it.
      add :state_known_at, :bigint
    end

    create constraint(:licensing_enterprise_request, :one_row, check: "id")

    create constraint(:licensing_enterprise_request, :state_is_known,
             check: "state IS NULL OR state IN ('waiting', 'accepted', 'licensed', 'closed')"
           )

    execute "INSERT INTO licensing_enterprise_request (id) VALUES (true)", ""
  end
end

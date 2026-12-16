defmodule Ehos.Repo.Migrations.CreateLicensingRegistrationAndReport do
  use Ecto.Migration

  # D-212 (#2607): what the installation keeps of its calls to the license server. The registration
  # it started, while the administrator enters the code, so every node shows the code; and its
  # report: whether it sends the full report or the minimal one, when the next one is due, how many
  # failed in a row, and the exact body of the last one sent with how it ended.
  def change do
    create table(:licensing_registration, primary_key: false) do
      # One row: a new registration replaces the one before.
      add :id, :boolean, primary_key: true, default: true
      add :device_code, :text, null: false
      add :user_code, :text, null: false
      add :verification_uri, :text, null: false
      add :verification_uri_complete, :text
      # Seconds between two polls, raised by 5 at each `slow_down`.
      add :interval, :integer, null: false
      add :next_poll_at, :bigint, null: false
      add :expires_at, :bigint, null: false
      add :state, :text, null: false
      add :started_by_id, references(:principals, type: :binary_id, on_delete: :nilify_all)
      add :started_at, :bigint, null: false
    end

    create constraint(:licensing_registration, :one_row, check: "id")

    create constraint(:licensing_registration, :state_is_known,
             check: "state IN ('pending', 'registered', 'denied', 'expired', 'failed')"
           )

    create table(:licensing_report, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      # D-212: on by default; off, the call carries only its minimum.
      add :full, :boolean, null: false, default: true
      # When the next report is due, in seconds since the Unix epoch; none until one is scheduled.
      add :next_at, :bigint
      add :failures, :integer, null: false, default: 0
      # The last report exactly as it was sent, when, and how it ended.
      add :body, :text
      add :sent_at, :bigint
      add :result, :text
    end

    create constraint(:licensing_report, :one_row, check: "id")

    execute "INSERT INTO licensing_report (id) VALUES (true)", ""
  end
end

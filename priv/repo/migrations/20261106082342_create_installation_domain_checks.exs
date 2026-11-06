defmodule Ehos.Repo.Migrations.CreateInstallationDomainChecks do
  use Ecto.Migration

  # D-158, D-162 (#1282): the last check of the company's DNS records for the console's host, one
  # row for each host, so every governance node and a restart show the same. The console reads the
  # row of the host it serves.
  def change do
    create table(:installation_domain_checks, primary_key: false) do
      add :host, :text, primary_key: true
      # When the last check started: a check is claimed before it runs, so two never run at once.
      add :claimed_at, :utc_datetime_usec, null: false
      # When it ended, and what it found; NULL until the first ends.
      add :checked_at, :utc_datetime_usec
      # The person who asked for the check; NULL for EHOS's own check each day.
      add :checked_by, :text
      add :result, :map
    end
  end
end

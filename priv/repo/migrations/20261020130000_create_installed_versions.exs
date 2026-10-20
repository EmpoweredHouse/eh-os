defmodule Ehos.Repo.Migrations.CreateInstalledVersions do
  use Ecto.Migration

  # Which version of EHOS, from which commit, was installed when: bin/migrate adds a row the first
  # time an install or upgrade runs one (Ehos.Installation.record_installed/0).
  @role "ehos_app"

  def up do
    create table(:installed_versions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :version, :string, null: false
      # NULL when the image did not say which commit it was built from.
      add :commit, :text
      add :installed_at, :utc_datetime_usec, null: false
    end

    # One row each, a build that says no commit included: two pods starting together insert once.
    create unique_index(:installed_versions, [:version, :commit], nulls_distinct: false)

    # What was installed is the owner's to write, as bin/migrate does; the server only reads it.
    execute("REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON installed_versions FROM #{@role}")
  end

  def down do
    drop table(:installed_versions)
  end
end

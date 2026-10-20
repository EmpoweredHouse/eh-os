defmodule Ehos.Repo.Migrations.CreateInstalledVersions do
  use Ecto.Migration

  # Which version of EHOS, from which commit, was installed when: bin/migrate adds a row on every
  # install and upgrade that brings another one (Ehos.Installation.record_installed/0).
  def change do
    create table(:installed_versions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :version, :string, null: false
      # NULL when the image did not say which commit it was built from.
      add :commit, :string
      add :installed_at, :utc_datetime_usec, null: false
    end

    create index(:installed_versions, [:installed_at])
  end
end

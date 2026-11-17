defmodule Ehos.Repo.Migrations.AddLocationToResources do
  use Ecto.Migration

  # D-170: where a database outside the installation is, as the chart lists it. None of it is
  # secret, and a person sees it. An instance in ehos-data has none: its address is derived from
  # its name.
  def change do
    alter table(:resources) do
      add :host, :string
      add :port, :integer
      add :database, :string
    end

    create constraint(:resources, :location_of_external,
             check: """
             CASE provider
               WHEN 'external' THEN host IS NOT NULL AND port IS NOT NULL AND database IS NOT NULL
               ELSE host IS NULL AND port IS NULL AND database IS NULL
             END
             """
           )
  end
end

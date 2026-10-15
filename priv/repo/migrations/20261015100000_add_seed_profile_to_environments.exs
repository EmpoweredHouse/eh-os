defmodule Ehos.Repo.Migrations.AddSeedProfileToEnvironments do
  use Ecto.Migration

  # D-98: an ephemeral environment keeps the seed profile its template named when it was made, as
  # it keeps its quota and bindings, so a later change to the template seeds nothing differently.
  # Production has none: it is never seeded.
  def change do
    alter table(:environments) do
      add :seed_profile, :string
    end

    create constraint(:environments, :production_has_no_seed_profile,
             check: "type <> 'production' OR seed_profile IS NULL"
           )
  end
end

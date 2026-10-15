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

    # One made before this has no copy: it takes its template's profile as the template names it
    # now, which is what its seed would have run with had it been copied then, unless the template
    # changed since. Without it, its seed would run with no profile at all.
    execute(
      """
      UPDATE environments e SET seed_profile = t.seed_profile
      FROM environment_templates t
      WHERE e.template_id = t.id AND e.type = 'ephemeral'
      """,
      ""
    )
  end
end

defmodule Ehos.Repo.Migrations.AddBuildToDeployments do
  use Ecto.Migration

  # D-146, #1037: a deployment made from a build keeps it, and a promotion or a rotation of that
  # deployment keeps it too. A build a deployment names is kept for good: its foreign key restricts
  # the expirer's delete, which asks first whether a deployment names it. Nil for a deployment made
  # from files, and for every one made before.
  def change do
    alter table(:deployments) do
      add :build_id, references(:application_builds, type: :binary_id, on_delete: :restrict)
    end

    # The expirer asks, of each build, whether a deployment names it; the foreign key's check on a
    # delete asks the same.
    create index(:deployments, [:build_id], where: "build_id IS NOT NULL")

    # A deployment by commit finds the builds whose commit GitHub's token named; by `latest`, the
    # index on the application and the ref serves.
    create index(:application_builds, [:application_id, :commit], where: "commit IS NOT NULL")
  end
end

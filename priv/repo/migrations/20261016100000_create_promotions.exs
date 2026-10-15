defmodule Ehos.Repo.Migrations.CreatePromotions do
  use Ecto.Migration

  # D-105: a promotion of a candidate, a deployment active in an ephemeral environment of its
  # application, to one production environment. It keeps what its approval binds to: the
  # candidate's image and digests, and the version in force in production when it was requested.
  # Once approved, it names the production deployment it decided.
  def change do
    create table(:promotions, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :candidate_id, references(:deployments, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :manifest_version_id,
          references(:manifest_versions, type: :binary_id, on_delete: :restrict),
          null: false

      add :image, :string, null: false
      add :image_digest, :string, null: false
      add :manifest_digest, :string, null: false
      add :authority_digest, :string, null: false
      add :in_force_digest, :string
      add :state, :string, null: false
      add :reason, :text

      add :requested_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :decided_by_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :decided_at, :utc_datetime_usec
      add :four_eyes, :boolean
      add :self_approved, :boolean
      add :deployment_id, references(:deployments, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:promotions, :state_is_known,
             check: "state IN ('requested', 'approved', 'refused', 'withdrawn')"
           )

    # An approval names who made it, under which rule, and the production deployment it decided.
    create constraint(:promotions, :approved_is_whole,
             check:
               "state <> 'approved' OR (decided_by_id IS NOT NULL AND decided_at IS NOT NULL " <>
                 "AND four_eyes IS NOT NULL AND self_approved IS NOT NULL " <>
                 "AND deployment_id IS NOT NULL)"
           )

    create constraint(:promotions, :requested_is_undecided,
             check: "state <> 'requested' OR (decided_at IS NULL AND deployment_id IS NULL)"
           )

    create constraint(:promotions, :reason_is_bounded, check: "char_length(reason) <= 1024")

    # A newer request withdraws an older one: one waits per application and production environment.
    create unique_index(:promotions, [:application_id, :environment_id],
             where: "state = 'requested'",
             name: :promotions_one_requested_index
           )

    create index(:promotions, [:application_id, :inserted_at])
    create index(:promotions, [:candidate_id])
    create index(:promotions, [:environment_id])
    # Every foreign key restricts deletion, which looks for promotions naming the row.
    create index(:promotions, [:manifest_version_id])
    create index(:promotions, [:requested_by_id])
    create index(:promotions, [:decided_by_id])
    create unique_index(:promotions, [:deployment_id], where: "deployment_id IS NOT NULL")
  end
end

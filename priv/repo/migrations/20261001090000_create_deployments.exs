defmodule Ehos.Repo.Migrations.CreateDeployments do
  use Ecto.Migration

  # D-52, D-53: a deployment of one application's image, with its manifest, to one environment,
  # decided by a person, and the state the operator's status moves it through.
  def change do
    create table(:deployments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      # D-52: the manifest it was deployed with, kept forever under its digest.
      add :manifest_version_id,
          references(:manifest_versions, type: :binary_id, on_delete: :restrict),
          null: false

      # The image by digest, `<repository>@sha256:<digest>`, and its digest alone, which the running
      # pod's imageID is compared with (D-53).
      add :image, :string, null: false
      add :image_digest, :string, null: false
      add :manifest_digest, :string, null: false
      add :authority_digest, :string, null: false

      # D-55: the names its entries' Services, routes and host labels have in the environment,
      # which no other application's there may have, and its object's in ehos-system,
      # `<application>-<environment>`, which no other pair's may be.
      add :names, {:array, :string}, null: false
      add :object, :string, null: false

      # D-53: pending, activating, active, failed or superseded, and why it failed, when it did.
      add :state, :string, null: false
      add :failure, :string, size: 1024

      add :deployed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      # To the microsecond: which of two deployments is the later decides what holds a name.
      timestamps(type: :utc_datetime_usec)
    end

    create index(:deployments, [:application_id, :environment_id, :inserted_at])
    create index(:deployments, [:environment_id, :state])
    create index(:deployments, [:object])

    create constraint(:deployments, :state_is_known,
             check: "state IN ('pending', 'activating', 'active', 'failed', 'superseded')"
           )

    # Ehos.Cluster.image_by_digest/0, in ASCII alone, so PostgreSQL reads it as Elixir does.
    create constraint(:deployments, :image_is_pinned,
             check:
               "image ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?" <>
                 "(/[a-z0-9]([a-z0-9._-]*[a-z0-9])?)+@sha256:[a-f0-9]{64}$' " <>
                 "AND image LIKE '%@' || image_digest"
           )

    create constraint(:deployments, :failure_is_a_failed_deployments,
             check: "(failure IS NULL) OR state = 'failed'"
           )
  end
end

defmodule Ehos.Repo.Migrations.CreateDeploymentIdentities do
  use Ecto.Migration

  # D-110: an application's trust of GitHub Actions in one repository is a principal of its own,
  # the deployment identity, whose id the trust's row shares (D-37). A trust is never edited and
  # never deleted: removing it marks it, and the principal stays for the record.
  def up do
    drop constraint(:principals, :kind_is_known)

    create constraint(:principals, :kind_is_known,
             check: "kind IN ('person', 'agent', 'workload', 'deployment_identity')"
           )

    create table(:deployment_identities, primary_key: false) do
      add :id, references(:principals, type: :binary_id, on_delete: :restrict), primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      # GitHub's immutable ids, which a rename, a transfer or a repository made again under the
      # same name does not keep; the name is for display.
      add :repository_owner_id, :bigint, null: false
      add :repository_id, :bigint, null: false
      add :repository, :string, null: false
      add :refs, {:array, :string}, null: false
      add :environments, {:array, :string}, null: false, default: []
      add :ref_protected, :boolean, null: false, default: false
      add :workflow, :string

      add :created_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :removed_at, :utc_datetime
      add :removed_by_id, references(:principals, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create constraint(:deployment_identities, :ids_are_positive,
             check: "repository_owner_id > 0 AND repository_id > 0"
           )

    create constraint(:deployment_identities, :accepts_a_ref, check: "cardinality(refs) > 0")

    create constraint(:deployment_identities, :removed_together,
             check: "(removed_at IS NULL) = (removed_by_id IS NULL)"
           )

    # One trust in force per application and repository; a removed one frees the pair.
    create unique_index(:deployment_identities, [:application_id, :repository_id],
             where: "removed_at IS NULL",
             name: :deployment_identities_in_force_index
           )

    # The exchange looks a token's repository up among the trusts in force; a list reads an
    # application's newest first, the removed ones included.
    create index(:deployment_identities, [:repository_id], where: "removed_at IS NULL")
    create index(:deployment_identities, [:application_id, :inserted_at])
  end

  # The audit record is never cut: once it names a deployment identity, the rollback stops and says
  # so, as D-81's does for a workload.
  def down do
    execute """
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1 FROM audit_events e JOIN principals p ON p.id IN (e.actor_id, e.subject_id)
        WHERE p.kind = 'deployment_identity'
      ) THEN
        RAISE EXCEPTION 'the audit record names a deployment identity, so D-110 cannot be rolled back';
      END IF;
    END
    $$
    """

    drop table(:deployment_identities)
    execute "DELETE FROM principals WHERE kind = 'deployment_identity'"
    drop constraint(:principals, :kind_is_known)

    create constraint(:principals, :kind_is_known,
             check: "kind IN ('person', 'agent', 'workload')"
           )
  end
end

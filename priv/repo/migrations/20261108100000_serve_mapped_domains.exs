defmodule Ehos.Repo.Migrations.ServeMappedDomains do
  use Ecto.Migration

  # D-155 (#1371), second part: a mapping reaches the cluster.
  #
  # `served_domains` belongs to the deployments: for one application in one environment, the
  # `spec.domains` the governance plane writes into each EhosDeployment there, beside the recorded
  # decision's spec, which stays as it was decided; and what the operator last reported, its
  # `status.domains` and the domains of the last available spec, which the deployments' poller
  # keeps. `Ehos.Domains` writes `domains` and reads the rest.
  #
  # A mapping gains `switched`, the mark D-155 puts in the spec once the client accepts the domain;
  # `removal`, the phase of removing a switched mapping, which keeps its row until the rollout back
  # is complete; the counters of checks in a row that agreed and that did not, for a lost mapping;
  # and `failure`, cert-manager's reason for a failed one.
  def change do
    create table(:served_domains, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :delete_all),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :delete_all),
        null: false

      add :domains, {:array, :map}, null: false, default: []
      add :reported, {:array, :map}, null: false, default: []
      add :available, {:array, :map}, null: false, default: []

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:served_domains, [:application_id, :environment_id])

    alter table(:domain_mappings) do
      add :switched, :boolean, null: false, default: false
      add :removal, :text
      add :agreed, :integer, null: false, default: 0
      add :not_agreed, :integer, null: false, default: 0
      add :failure, :text
    end

    create constraint(:domain_mappings, :removal_is_known,
             check: "removal IS NULL OR removal IN ('canonical', 'rollback')"
           )

    # The checker asks DNS of a mapping waiting for it, at Switching, and of a switched one every
    # hour; and advances the mappings the cluster moves on.
    drop index(:domain_mappings, [:next_check_at], where: "state = 'waiting_for_dns'")

    create index(:domain_mappings, [:next_check_at],
             where: "state IN ('waiting_for_dns', 'switching', 'active', 'lost') AND removal IS NULL"
           )
  end
end

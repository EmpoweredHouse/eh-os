defmodule Ehos.Repo.Migrations.CreateDomainMappings do
  use Ecto.Migration

  # D-155 (#1371): a domain of the company's own mapped to one public entry of an application in a
  # production environment, by someone who holds ehos.domain.manage. One mapping per domain, and per
  # application × environment × entry. A removal deletes the row once nothing of it is left in the
  # cluster; the audit record keeps who did what, and when.
  #
  # The DNS check's last result, when it ran, and when the next is due, which a node claims by
  # moving it forward, so one node checks a mapping at a time; `disagreed` counts the checks in a
  # row that did not agree, for the backoff and for a lost mapping.
  def change do
    create table(:domain_mappings, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :text, null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :entry, :text, null: false
      add :state, :text, null: false

      add :mapped_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :check, :map
      add :checked_at, :utc_datetime_usec
      add :next_check_at, :utc_datetime_usec, null: false
      add :disagreed, :integer, null: false, default: 0

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:domain_mappings, [:name])
    create unique_index(:domain_mappings, [:application_id, :environment_id, :entry])
    # The checker's pass asks for the mappings waiting for DNS whose check is due.
    create index(:domain_mappings, [:next_check_at], where: "state = 'waiting_for_dns'")

    create constraint(:domain_mappings, :state_is_known,
             check:
               "state IN ('waiting_for_dns', 'issuing', 'switching', 'active', 'failed', 'lost')"
           )

    create constraint(:domain_mappings, :name_is_short, check: "char_length(name) <= 200")
  end
end

defmodule Ehos.Repo.Migrations.CreateParkedRequests do
  use Ecto.Migration

  # D-216, #2129: a person's request about parked messages, committed with its decision before it
  # reaches the environment's object, and kept until the cluster took it: a decision that rolls
  # back writes nothing there, and a write the cluster did not take is tried again by the poller.
  @role "ehos_app"

  def up do
    create table(:parked_requests, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :action, :text, null: false
      add :consumer, :text, null: false
      add :sequence, :bigint
      add :parked_id, :text
      add :parked_at, :utc_datetime

      # The database's clock, read after the decision's lock, orders the requests of an
      # environment as their decisions were made, whichever node made them.
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("clock_timestamp()")
    end

    # Read in their order, by environment, by each decision and the poller's pass.
    create index(:parked_requests, [:environment_id, :inserted_at])

    create constraint(:parked_requests, :action_is_known, check: "action IN ('deliver', 'drop')")

    # A request is written once, and deleted once the cluster took it.
    execute("REVOKE UPDATE, TRUNCATE ON parked_requests FROM #{@role}")
  end

  def down do
    drop table(:parked_requests)
  end
end

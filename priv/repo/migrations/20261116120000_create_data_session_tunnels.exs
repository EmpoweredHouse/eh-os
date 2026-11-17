defmodule Ehos.Repo.Migrations.CreateDataSessionTunnels do
  use Ecto.Migration

  # D-149: each open tunnel of a session, as a data gateway's replica resolved it and last reported
  # it, so that a session never has more than its role's three connections open through the
  # gateways. A replica's tunnels not reported for thirty seconds lapse.
  def change do
    create table(:data_session_tunnels, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :session_id, references(:data_sessions, type: :binary_id, on_delete: :delete_all),
        null: false

      add :replica, :string, null: false
      add :reported_at, :utc_datetime_usec, null: false
      # When the replica took the newest report that named it, by the replica's clock; none until
      # a report names it.
      add :as_of, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:data_session_tunnels, [:session_id])
    create index(:data_session_tunnels, [:replica])

    # When each replica took its newest applied report, by its own clock: a report it took before
    # that is stale. When that report arrived, by the governance plane's, to remove a replica long
    # gone.
    create table(:data_gateway_replicas, primary_key: false) do
      add :replica, :string, primary_key: true
      add :as_of, :utc_datetime_usec, null: false
      add :reported_at, :utc_datetime_usec, null: false
    end
  end
end

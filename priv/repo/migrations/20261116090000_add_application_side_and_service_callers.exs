defmodule Ehos.Repo.Migrations.AddApplicationSideAndServiceCallers do
  use Ecto.Migration

  # D-175 (#1619): where a utility service names a host outside, a service agreement holds only
  # once a person who may approve the application's releases there agrees for the application.
  # Who did, and when; cleared when the service's side gives the agreement again.
  #
  # A promotion of a utility service that adds a host keeps the hosts it adds and the applications
  # with a service agreement there when it is requested, so its approval can tell a host or a
  # caller that came after.
  def change do
    alter table(:service_agreements) do
      add :application_agreed_by_id,
          references(:principals, type: :binary_id, on_delete: :restrict)

      add :application_agreed_at, :utc_datetime_usec
    end

    create constraint(:service_agreements, :application_side_is_whole,
             check: "(application_agreed_by_id IS NULL) = (application_agreed_at IS NULL)"
           )

    alter table(:promotions) do
      add :adds_hosts, {:array, :string}, null: false, default: []
      add :callers, {:array, :binary_id}, null: false, default: []
    end

    create constraint(:promotions, :callers_are_of_added_hosts,
             check: "adds_hosts <> '{}' OR callers = '{}'"
           )
  end
end

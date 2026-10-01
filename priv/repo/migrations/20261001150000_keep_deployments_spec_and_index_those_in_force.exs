defmodule Ehos.Repo.Migrations.KeepDeploymentsSpecAndIndexThoseInForce do
  use Ecto.Migration

  # D-65: the spec the decision wrote to the deployment's EhosDeployment, kept so that the poller
  # writes again exactly what was decided. A deployment decided before this has none, and is never
  # written again.
  #
  # With an earlier deployment marked superseded once a later one is active, the deployments that
  # can be in force, pending, activating or active, are a handful per application and environment,
  # whatever the history: what the queries for the one in force, and the poller, read. They name
  # the states as literals, which these indexes' predicates are proved against.
  def change do
    alter table(:deployments) do
      add :spec, :map
    end

    create index(:deployments, [:environment_id, :application_id, :inserted_at],
             name: :deployments_in_force_index,
             where: "state IN ('pending', 'activating', 'active')"
           )

    create index(:deployments, [:object],
             name: :deployments_in_force_object_index,
             where: "state IN ('pending', 'activating', 'active')"
           )
  end
end

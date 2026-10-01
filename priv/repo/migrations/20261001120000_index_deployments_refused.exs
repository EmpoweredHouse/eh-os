defmodule Ehos.Repo.Migrations.IndexDeploymentsRefused do
  use Ecto.Migration

  # An application's page lists the deployments refused in an environment from the audit record
  # (Ehos.Deployments.history/3). A refusal decided before the application existed has no
  # application_id, so the page finds them by the names the decision recorded in details.
  def change do
    create index(
             :audit_events,
             [
               "(details->>'application')",
               "(details->>'environment')",
               "occurred_at DESC"
             ],
             name: :audit_events_deployments_refused_index,
             where: "action = 'deployment.deploy' AND outcome = 'refused'"
           )
  end
end

defmodule Ehos.Repo.Migrations.AddWithdrawnDeploymentsAndGovernanceDecisions do
  use Ecto.Migration

  # D-100: a deployment withdrawn with its environment's teardown is withdrawn, not superseded; and
  # the governance plane's own decisions, an ephemeral environment's expiry, are recorded as its.
  def up do
    drop constraint(:deployments, :state_is_known)

    create constraint(:deployments, :state_is_known,
             check:
               "state IN ('pending', 'activating', 'active', 'failed', 'superseded', 'withdrawn')"
           )

    drop constraint(:audit_events, :via_is_known)

    create constraint(:audit_events, :via_is_known,
             check: "via IN ('console', 'release', 'api', 'governance')"
           )
  end

  # Back to before D-100, which a withdrawn deployment or a governance decision the record keeps
  # stops, as the record is never cut.
  def down do
    drop constraint(:audit_events, :via_is_known)
    create constraint(:audit_events, :via_is_known, check: "via IN ('console', 'release', 'api')")

    drop constraint(:deployments, :state_is_known)

    create constraint(:deployments, :state_is_known,
             check: "state IN ('pending', 'activating', 'active', 'failed', 'superseded')"
           )
  end
end

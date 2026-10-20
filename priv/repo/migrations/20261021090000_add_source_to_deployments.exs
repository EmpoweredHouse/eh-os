defmodule Ehos.Repo.Migrations.AddSourceToDeployments do
  use Ecto.Migration

  # D-129: where a deployment came from, beside its digest: the GitHub run its credential was
  # exchanged for, or what its deployer stated; nil for one made before, or with neither.
  def change do
    alter table(:deployments) do
      add :source, :map
    end

    # A deployment finds the exchange that issued its credential by the credential's jti.
    create index(:audit_events, ["(details->>'credential_jti')"],
             name: :audit_events_exchange_credential_jti_index,
             where: "action = 'deployment_identity.exchange' AND outcome = 'allowed'"
           )
  end
end

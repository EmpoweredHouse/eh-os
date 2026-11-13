defmodule Ehos.Repo.Migrations.AddKindToApplications do
  use Ecto.Migration

  # D-175 (#1589): what kind of workload a name is, written when its first manifest registers it and
  # never changed. Every row before this one was registered from a manifest that offers
  # capabilities and roles, which only an application's does, so each is an application.
  #
  # The default stays: while an upgrade rolls out, a governance plane of the release before this
  # one still registers applications, and inserts no kind. Such a pod checks no kind either, so
  # until the rollout ends it can keep an application's manifest under a name the new release has
  # just registered as a utility service, and deploy it. It cannot read a utility service's
  # manifest. The new release refuses every later deployment, build and promotion of that
  # version; a rotation of the deployment in force keeps it until another deployment replaces it.
  def change do
    alter table(:applications) do
      add :kind, :text, null: false, default: "application"
    end

    create constraint(:applications, :applications_kind,
             check: "kind IN ('application', 'service')"
           )
  end
end

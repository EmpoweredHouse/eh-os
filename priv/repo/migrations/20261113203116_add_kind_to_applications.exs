defmodule Ehos.Repo.Migrations.AddKindToApplications do
  use Ecto.Migration

  # D-175 (#1589): what kind of workload a name is, written when its first manifest registers it and
  # never changed. Every row before this one was registered from a manifest that offers
  # capabilities and roles, which only an application's does, so each is an application.
  #
  # The default stays: while an upgrade rolls out, a governance plane of the release before this
  # one still registers applications, and inserts no kind.
  def change do
    alter table(:applications) do
      add :kind, :text, null: false, default: "application"
    end

    create constraint(:applications, :applications_kind,
             check: "kind IN ('application', 'service')"
           )
  end
end

defmodule Ehos.Repo.Migrations.MarkWhenAnEnvironmentWasExtended do
  use Ecto.Migration

  # #2369: Home offers Extend in the last quarter of an ephemeral environment's life, counted from
  # its creation or its last extension. An environment extended before this migration counts from
  # its creation until it is extended again.
  def change do
    alter table(:environments) do
      add :extended_at, :utc_datetime
    end
  end
end

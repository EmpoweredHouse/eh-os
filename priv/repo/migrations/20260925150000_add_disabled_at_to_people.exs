defmodule Ehos.Repo.Migrations.AddDisabledAtToPeople do
  use Ecto.Migration

  def change do
    # D-31: ehos.people.manage disables and re-enables people. A disabled person keeps their row
    # and their principal (D-37), and cannot sign in.
    alter table(:people) do
      add :disabled_at, :utc_datetime
    end
  end
end

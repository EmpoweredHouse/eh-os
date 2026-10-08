defmodule Ehos.Repo.Migrations.AddNameToPeople do
  use Ecto.Migration

  # D-80: a person's name, optional, as they want it shown. Ehos.Accounts.Person bounds it (D-75).
  def change do
    alter table(:people) do
      add :name, :text
    end
  end
end

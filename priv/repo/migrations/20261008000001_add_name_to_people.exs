defmodule Ehos.Repo.Migrations.AddNameToPeople do
  use Ecto.Migration

  # D-80: a person's name, optional, as they want it shown. Ehos.Accounts.Person bounds it (D-75).
  def change do
    alter table(:people) do
      add :name, :text
    end

    # The bound D-75 sets, held by the database too, for any write that passes the changeset by.
    create constraint(:people, :name_length, check: "octet_length(name) <= 2048")
  end
end

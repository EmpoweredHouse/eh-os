defmodule Ledger.Repo.Migrations.AddEhOsContract do
  use Ecto.Migration

  def up do
    Oban.Migration.up()
    EhOsContract.Migrations.up()
    EhOsContract.Auth.Migrations.up()
  end

  def down do
    EhOsContract.Auth.Migrations.down()
    EhOsContract.Migrations.down()
    Oban.Migration.down()
  end
end

defmodule Ledger.Repo.Migrations.AddEhosContract do
  use Ecto.Migration

  def up do
    Oban.Migration.up()
    EhosContract.Migrations.up()
    EhosContract.Auth.Migrations.up()
  end

  def down do
    EhosContract.Auth.Migrations.down()
    EhosContract.Migrations.down()
    Oban.Migration.down()
  end
end

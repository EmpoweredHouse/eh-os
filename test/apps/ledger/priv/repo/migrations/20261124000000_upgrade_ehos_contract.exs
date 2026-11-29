defmodule Ledger.Repo.Migrations.UpgradeEhosContract do
  # #1853: from eh-os-contract at bce10fa to ehos_contract v0.16.0. On a new database the first
  # migration already makes the engine's tables at version 7 and the credentials' at version 4,
  # and this does nothing. A database that the first migration made at bce10fa holds the engine's
  # tables from before its 0.3.0, which no release upgrades: here the engine stops the migration
  # and says to drop the database and create it again, rather than start on tables it cannot read.
  use Ecto.Migration

  def up do
    EhosContract.Migrations.up(version: 7)
    EhosContract.Auth.Migrations.up(version: 4)
  end

  def down do
    EhosContract.Auth.Migrations.down(version: 4)
    EhosContract.Migrations.down(version: 7)
  end
end

defmodule Ehos.Repo.Migrations.LetTheOnlyPeopleManagerConfirmTheirOwnGitHubAccount do
  use Ecto.Migration

  # D-152: the only people manager confirms their own claim, so a link's confirmer may be its
  # person. Whether nobody else could confirm is decided under the bindings' lock
  # (Ehos.DeploymentIdentities.GitHubAccounts), which a check constraint cannot read.
  def up do
    drop constraint(:github_accounts, :confirmed_by_another)
  end

  def down do
    create constraint(:github_accounts, :confirmed_by_another,
             check: "confirmed_by_id IS NULL OR confirmed_by_id <> person_id"
           )
  end
end

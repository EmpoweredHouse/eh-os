defmodule Ehos.Repo.Migrations.LetTheOnlyPeopleManagerConfirmTheirOwnGitHubAccount do
  use Ecto.Migration

  # D-152: the only people manager confirms their own claim, so a link's confirmer may be its
  # person. Whether nobody else could confirm is decided under the bindings' lock
  # (Ehos.DeploymentIdentities.GitHubAccounts), which a check constraint cannot read.
  def up do
    drop constraint(:github_accounts, :confirmed_by_another)
  end

  # Back under D-110, a link its own person confirmed is a claim again, waiting for another.
  def down do
    execute """
    UPDATE github_accounts SET confirmed_at = NULL, confirmed_by_id = NULL
    WHERE confirmed_by_id = person_id
    """

    create constraint(:github_accounts, :confirmed_by_another,
             check: "confirmed_by_id IS NULL OR confirmed_by_id <> person_id"
           )
  end
end

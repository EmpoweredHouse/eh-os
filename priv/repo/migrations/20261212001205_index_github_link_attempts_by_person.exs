defmodule Ehos.Repo.Migrations.IndexGithubLinkAttemptsByPerson do
  use Ecto.Migration

  # #2337: a delete or an update of a person checks the foreign key of `github_link_attempts`,
  # and the partial indexes on `person_id` cannot serve that check. The table stays small, since
  # the pruner removes each attempt an hour after it expires, so the index is built in the
  # migration's transaction, not concurrently.
  def change do
    create index(:github_link_attempts, [:person_id])
  end
end

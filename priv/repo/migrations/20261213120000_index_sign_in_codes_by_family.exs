defmodule Ehos.Repo.Migrations.IndexSignInCodesByFamily do
  use Ecto.Migration

  # A redeemed code stays while its refresh family has a token, so attesto's revocation of a
  # family's access tokens (Ehos.SignIn.CodeStore.revoke_family_access_tokens/1) finds the
  # family's codes by an index and does not read the table whole. The table holds the sign-ins of
  # the refresh families still alive, days of a company's sign-ins, and the pruner removes the
  # rest, so the index is built in the migration's transaction, not concurrently, as the table's
  # other indexes were.
  #
  # ANALYZE keeps statistics of an index's expression, and with them the planner reads both
  # tables whole for the pruner's batch, whose rows each ask whether their family has a token
  # (Ehos.SignIn.CodeStore.prunable/1, test/ehos/repo/prune_test.exs). The index keeps none.
  def up do
    create index(:sign_in_codes, ["(consumed_meta->>'family_id')"],
             name: :sign_in_codes_family_index
           )

    execute "ALTER INDEX sign_in_codes_family_index ALTER COLUMN 1 SET STATISTICS 0"
  end

  def down do
    drop index(:sign_in_codes, [], name: :sign_in_codes_family_index)
  end
end

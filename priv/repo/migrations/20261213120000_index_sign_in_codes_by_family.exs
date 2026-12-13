defmodule Ehos.Repo.Migrations.IndexSignInCodesByFamily do
  use Ecto.Migration

  # A redeemed code stays while its refresh family has a token, so attesto's revocation of a
  # family's access tokens (Ehos.SignIn.CodeStore.revoke_family_access_tokens/1) finds the
  # family's codes by an index and does not read the table whole. The table holds the sign-ins of
  # the refresh families still alive, days of a company's sign-ins, and the pruner removes the
  # rest, so the index is built in the migration's transaction, not concurrently, as the table's
  # other indexes were.
  def change do
    create index(:sign_in_codes, ["(consumed_meta->>'family_id')"],
             name: :sign_in_codes_family_index
           )
  end
end

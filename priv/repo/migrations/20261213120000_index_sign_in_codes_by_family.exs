defmodule Ehos.Repo.Migrations.IndexSignInCodesByFamily do
  use Ecto.Migration

  # A redeemed code stays while its refresh family has a token, so attesto's revocation of a
  # family's access tokens (Ehos.SignIn.CodeStore.revoke_family_access_tokens/1) finds the
  # family's codes by an index and does not read the table whole.
  def change do
    create index(:sign_in_codes, ["(consumed_meta->>'family_id')"],
             name: :sign_in_codes_family_index
           )
  end
end

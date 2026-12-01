defmodule Ehos.Repo.Migrations.AddStatesToSignInCodes do
  use Ecto.Migration

  # #2017: attesto 2.23.0's code store keeps a code's grant in every state, flags a claimed code
  # revoked, and links a code to the access token issued with it. Additive only: `data` keeps its
  # meaning (the grant while the code is live, NULL once claimed) and `consumed_meta` its meaning
  # (the redemption), so a node of the release before claims and finishes a code the same way
  # while the release rolls out.
  def up do
    alter table(:sign_in_codes) do
      # The grant, kept unchanged in every state; NULL on a row a node of the release before wrote.
      add :grant_data, :map
      # When the code was claimed: it is kept at least 300 seconds after.
      add :claimed_at, :bigint
      # A claimed code presented again, or cut off by a sign-out, before its redemption finished.
      add :revoked, :boolean, null: false, default: false
      add :access_token_jti, :string
      add :access_token_expires_at, :bigint
      add :access_token_revoked, :boolean, null: false, default: false
    end

    flush()

    execute "UPDATE sign_in_codes SET grant_data = data WHERE data IS NOT NULL"

    drop index(:sign_in_codes, [], name: :sign_in_codes_sid_index)

    create index(:sign_in_codes, ["(COALESCE(grant_data, data)->'claims'->>'sid')"],
             name: :sign_in_codes_sid_index
           )

    # A password change ends a person's sign-ins at a client by the grant's subject, and the table
    # now keeps a redeemed code while its refresh family lives.
    create index(:sign_in_codes, ["(COALESCE(grant_data, data)->>'subject')"],
             name: :sign_in_codes_subject_index
           )

    create index(:sign_in_codes, [:access_token_jti], where: "access_token_jti IS NOT NULL")
  end

  def down do
    drop index(:sign_in_codes, [:access_token_jti])
    drop index(:sign_in_codes, [], name: :sign_in_codes_subject_index)
    drop index(:sign_in_codes, [], name: :sign_in_codes_sid_index)
    create index(:sign_in_codes, ["(data->'claims'->>'sid')"], name: :sign_in_codes_sid_index)

    alter table(:sign_in_codes) do
      remove :grant_data
      remove :claimed_at
      remove :revoked
      remove :access_token_jti
      remove :access_token_expires_at
      remove :access_token_revoked
    end
  end
end

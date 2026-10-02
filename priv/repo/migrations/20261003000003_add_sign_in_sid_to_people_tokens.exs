defmodule Ehos.Repo.Migrations.AddSignInSidToPeopleTokens do
  use Ecto.Migration

  # D-64: a console session names, in `sign_in_sid`, what it signs in to through EHOS, so that
  # ending the session ends them. Kept with the session's token, not in the cookie session, which a
  # browser restart or another sign-in loses. And the sessions ended, which a sign-in under way
  # when one ended checks before it commits.
  def change do
    alter table(:people_tokens) do
      add :sign_in_sid, :string
    end

    # Ending a session deletes every token it was reissued as, by this id.
    create index(:people_tokens, [:sign_in_sid])

    # Sessions from before: each one its own, as PersonToken.new_sign_in_sid/0 would give it.
    execute(
      """
      UPDATE people_tokens
      SET sign_in_sid = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
      WHERE context = 'session'
      """,
      ""
    )

    create table(:sign_in_ended_sessions, primary_key: false) do
      add :sid, :string, primary_key: true
      add :ended_at, :bigint, null: false
    end

    create index(:sign_in_ended_sessions, [:ended_at])
  end
end

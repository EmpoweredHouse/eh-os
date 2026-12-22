defmodule Ehos.Repo.Migrations.AddFactorsToPeopleTokens do
  use Ecto.Migration

  # D-257 (#2816): a session records how its person signed in. A session from before this migration
  # has no first factor, and counts as one factor.
  def change do
    alter table(:people_tokens) do
      add :first_factor, :string
      add :second_factor, :string
      add :second_factor_at, :utc_datetime
    end

    create constraint(:people_tokens, :second_factor_given_at,
             check: "(second_factor IS NULL) = (second_factor_at IS NULL)"
           )
  end
end

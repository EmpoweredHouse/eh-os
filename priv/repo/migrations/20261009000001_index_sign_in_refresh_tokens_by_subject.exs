defmodule Ehos.Repo.Migrations.IndexSignInRefreshTokensBySubject do
  use Ecto.Migration

  # D-89: a password changed revokes the person's terminal sign-ins, found by subject, without
  # scanning every client's refresh tokens.
  def change do
    create index(:sign_in_refresh_tokens, ["(data->>'subject')"],
             name: :sign_in_refresh_tokens_subject_index
           )
  end
end

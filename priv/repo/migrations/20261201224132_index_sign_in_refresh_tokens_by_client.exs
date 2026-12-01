defmodule Ehos.Repo.Migrations.IndexSignInRefreshTokensByClient do
  use Ecto.Migration

  # D-214: a client turned off, such as `mcp-inspector`, has its refresh tokens revoked, found by
  # client on every pass of the pruner, without scanning every client's refresh tokens.
  def change do
    create index(:sign_in_refresh_tokens, ["(data->>'client_id')"],
             name: :sign_in_refresh_tokens_client_index
           )
  end
end

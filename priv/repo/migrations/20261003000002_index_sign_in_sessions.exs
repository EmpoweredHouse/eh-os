defmodule Ehos.Repo.Migrations.IndexSignInSessions do
  use Ecto.Migration

  # D-64: signing a browser's session out finds its codes and refresh tokens by the `sid` their
  # grant names.
  def change do
    create index(:sign_in_refresh_tokens, ["(data->'claims'->>'sid')"],
             name: :sign_in_refresh_tokens_sid_index
           )

    create index(:sign_in_codes, ["(data->'claims'->>'sid')"], name: :sign_in_codes_sid_index)
  end
end

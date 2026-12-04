defmodule Ehos.SignInSessions.Code do
  @moduledoc """
  An authorization code, as `Ehos.SignIn.CodeStore` keeps it: by its hash, with its grant in
  every state, and what its redemption issued once that has completed.

  `data` holds the grant while the code is live and is NULL once a redemption claimed it;
  `consumed_meta` holds the redemption once it finished. The two say the code's state, as they
  did before attesto 2.23.0, so nodes of the release before read and write them the same way.
  `grant_data` keeps the grant in every state.
  """

  use Ecto.Schema

  @primary_key {:code_hash, :string, autogenerate: false}
  schema "sign_in_codes" do
    field :data, :map
    field :grant_data, :map
    field :expires_at, :integer
    field :claimed_at, :integer
    field :revoked, :boolean, default: false
    field :consumed_meta, :map
    field :access_token_jti, :string
    field :access_token_expires_at, :integer
    field :access_token_revoked, :boolean, default: false
  end

  @type t :: %__MODULE__{}
end

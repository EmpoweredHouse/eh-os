defmodule Ehos.SignInSessions.RefreshToken do
  @moduledoc """
  A refresh token, as `Ehos.SignIn.RefreshStore` keeps it: by its hash, in its sign-in's family,
  with the grant it renews, and, once rotated, the tombstone of its successor.
  """

  use Ecto.Schema

  @primary_key {:token_hash, :string, autogenerate: false}
  schema "sign_in_refresh_tokens" do
    field :family_id, :string
    field :generation, :integer
    field :data, :map
    field :expires_at, :integer
    field :consumed, :boolean, default: false
    field :consumed_at, :integer
    field :successor, :map
    # D-89: when it was issued, so the console says when a terminal was last used.
    field :issued_at, :utc_datetime
  end

  @type t :: %__MODULE__{}
end

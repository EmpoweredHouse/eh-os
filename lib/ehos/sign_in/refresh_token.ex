defmodule Ehos.SignIn.RefreshToken do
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
  end

  @type t :: %__MODULE__{}
end

defmodule Ehos.SignInSessions.Code do
  @moduledoc """
  An authorization code, as `Ehos.SignIn.CodeStore` keeps it: by its hash, with its context while
  it is unspent, and what its redemption issued once that has completed.
  """

  use Ecto.Schema

  @primary_key {:code_hash, :string, autogenerate: false}
  schema "sign_in_codes" do
    field :data, :map
    field :expires_at, :integer
    field :consumed_meta, :map
  end

  @type t :: %__MODULE__{}
end

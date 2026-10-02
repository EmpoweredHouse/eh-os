defmodule Ehos.SignIn.ClientAssertion do
  @moduledoc """
  A client assertion EHOS accepted (`private_key_jwt`, D-64): its `jti`, kept until it expires so
  that the same assertion is refused a second time, on every replica.
  """

  use Ecto.Schema

  @primary_key false
  schema "sign_in_client_assertions" do
    field :client_id, :string
    field :jti, :string
    field :expires_at, :integer
  end

  @type t :: %__MODULE__{}
end

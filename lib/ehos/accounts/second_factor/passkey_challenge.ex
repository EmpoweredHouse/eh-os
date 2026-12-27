defmodule Ehos.Accounts.SecondFactor.PasskeyChallenge do
  @moduledoc """
  A challenge of a sign-in with a passkey that a passkey answered (D-257), kept as its hash until
  it would have ended, so that a second answer to it is refused, on any node.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:challenge_hash, :binary, autogenerate: false}
  schema "passkey_challenges" do
    field :expires_at, :utc_datetime
    field :inserted_at, :utc_datetime
  end
end

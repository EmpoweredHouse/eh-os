defmodule Ehos.Accounts.SecondFactor.PasskeyChallenge do
  @moduledoc """
  A challenge that EHOS gave a browser for a sign-in with a passkey (D-257), kept as its hash
  until it is answered or ends, so that it is accepted once, on any node.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:challenge_hash, :binary, autogenerate: false}
  schema "passkey_challenges" do
    field :expires_at, :utc_datetime
    field :inserted_at, :utc_datetime
  end
end

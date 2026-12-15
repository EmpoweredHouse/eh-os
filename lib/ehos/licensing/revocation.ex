defmodule Ehos.Licensing.Revocation do
  @moduledoc """
  A signing key or a license revoked after the release was built (D-212): `kind` is `kid` or
  `jti`, and `exp` the end of a revoked EE license, a day after which its row may go. A key and a
  CE license stay revoked for good.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key false
  schema "license_revocations" do
    field :kind, :string, primary_key: true
    field :value, :string, primary_key: true
    field :exp, :integer
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end

defmodule Ehos.Licensing.StoredLicense do
  @moduledoc """
  A license the installation holds (D-212): the token as it was signed, which a node checks again
  each time it loads it, and the claims the queue orders by, so a row can be dropped without
  checking it again.
  """

  use Ecto.Schema

  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:jti, :string, autogenerate: false}
  @foreign_key_type :binary_id
  schema "licenses" do
    field :token, :string
    field :edition, :string
    field :iat, :integer
    field :nbf, :integer
    field :exp, :integer
    belongs_to :installed_by, Principal
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end

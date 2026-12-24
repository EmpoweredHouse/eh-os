defmodule Ehos.Licensing.StoredLicense do
  @moduledoc """
  A license the installation holds (D-212): the token as it was signed, which a node checks again
  each time it loads it, and the claims the queue orders by, and the `kid` that signed it and the
  features it names, so a row can be dropped, and the end of what it turned on written, without
  checking it again (D-247); and whether it came in the answer to a report from the license server its
  `iss` names, which D-254's rules for a key marked online read each time it is checked.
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
    field :kid, :string
    field :features, {:array, :string}, default: []
    field :from_report, :boolean, default: false
    belongs_to :installed_by, Principal
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end

defmodule Ehos.Secrets.Version do
  @moduledoc """
  One version of a secret, as OpenBao numbered it, with who set it and when (D-99). Never its
  value.
  """

  use Ecto.Schema

  alias Ehos.Authority.Principal
  alias Ehos.Secrets.Secret

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "secret_versions" do
    belongs_to :secret, Secret
    field :version, :integer
    belongs_to :set_by, Principal

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ehos.Secrets.Deletion do
  @moduledoc """
  A path whose values are deleted in OpenBao once the decision that deleted its secret has
  committed (#503): kept until OpenBao takes the deletion, so a decision that rolls back drops no
  value, and one OpenBao did not take is tried again by the next pass.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:path, :string, autogenerate: false}
  schema "secret_deletions" do
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ehos.Applications.Application do
  @moduledoc """
  An application EHOS governs. It exists from its first manifest on, and its name is the namespace
  of its capabilities and roles (D-32).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "applications" do
    field :name, :string

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

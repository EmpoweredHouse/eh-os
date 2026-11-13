defmodule Ehos.Applications.Application do
  @moduledoc """
  An application EHOS governs. It exists from its first manifest on, and its name is the namespace
  of its capabilities and roles (D-32).

  Its `kind` is what its first manifest said it is, an application or a utility service, and it
  never changes (D-175).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "applications" do
    field :name, :string
    field :kind, Ecto.Enum, values: [:application, :service], default: :application

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

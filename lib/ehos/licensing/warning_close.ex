defmodule Ehos.Licensing.WarningClose do
  @moduledoc """
  The warning a person last closed in the console (D-247): its end, its threshold and the features
  it named. The banner shows again for any other warning.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:person_id, :binary_id, autogenerate: false}
  schema "licensing_warning_closes" do
    field :ends_at, :integer
    field :threshold, Ecto.Enum, values: [:days_30, :days_7, :days_1, :lapse_day, :lapsed]
    field :features, {:array, :string}
    field :closed_at, :integer
  end
end

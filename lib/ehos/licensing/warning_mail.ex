defmodule Ehos.Licensing.WarningMail do
  @moduledoc """
  One recipient's message of a warning (D-247): the warning's end, threshold and features; when a
  node last claimed it, how many times it was tried, and when it was sent, in Unix seconds.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @typedoc "The threshold a message is sent at: 30, 7 or 1 days before the end, or the day of the lapse."
  @type threshold :: :days_30 | :days_7 | :days_1 | :lapse_day

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "licensing_warning_mails" do
    field :person_id, :binary_id
    field :ends_at, :integer
    field :threshold, Ecto.Enum, values: [:days_30, :days_7, :days_1, :lapse_day]
    field :features, {:array, :string}
    field :claimed_at, :integer
    field :tries, :integer, default: 0
    field :sent_at, :integer
  end
end

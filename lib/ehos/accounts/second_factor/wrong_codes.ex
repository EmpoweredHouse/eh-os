defmodule Ehos.Accounts.SecondFactor.WrongCodes do
  @moduledoc """
  How many wrong codes from an app a person gave in a row after one kind of first factor
  (D-257). At 100, codes from an app are refused after that kind until the count starts again.
  The database counts them, so every node sees the same count.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Factors

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id
  schema "second_factor_wrong_codes" do
    belongs_to :person, Ehos.Accounts.Person, primary_key: true
    field :first_factor, Ecto.Enum, values: Factors.firsts(), primary_key: true
    field :count, :integer

    timestamps(type: :utc_datetime, inserted_at: false)
  end
end

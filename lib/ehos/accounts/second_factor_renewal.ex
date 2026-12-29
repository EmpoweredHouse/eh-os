defmodule Ehos.Accounts.SecondFactorRenewal do
  @moduledoc """
  A renewal of the Enterprise feature `required_second_factor` after its cover ended (D-257): the
  end it closed, the requirement's day as it stood at that end (nil while it was off), when the
  renewal came, and when EHOS mailed the people it newly covers. A person whose
  account existed at the renewal and whom the requirement did not cover at that end gets a later
  day (`Ehos.Accounts.SecondFactorCover`).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          id: pos_integer(),
          lapsed_at: DateTime.t(),
          day_at_end: Date.t() | nil,
          renewed_at: DateTime.t(),
          mailed_at: DateTime.t() | nil
        }

  schema "second_factor_renewals" do
    field :lapsed_at, :utc_datetime
    field :day_at_end, :date
    field :renewed_at, :utc_datetime
    field :mailed_at, :utc_datetime
  end
end

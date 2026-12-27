defmodule Ehos.Accounts.SecondFactorRequirement do
  @moduledoc """
  The day from which every person needs a second factor (D-257, #2952): a sign-in without one then
  opens nothing but the page that adds a factor, and its open pages close. The requirement starts
  at 00:00 UTC that day. It is one row, or none while nobody is required to have one.

  Nothing here reads the license: a lapsed Enterprise license leaves the row as it is, so the
  requirement stays in force, also for a person who joins later and for a day not reached yet.
  `Ehos.RequiredSecondFactor` changes the row, and asks the license where a change widens what the
  requirement asks for. `Ehos.Accounts` reads it.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ehos.Accounts.Person
  alias Ehos.Repo

  @type t :: %__MODULE__{
          id: true,
          starts_on: Date.t(),
          set_by_id: Ecto.UUID.t() | nil,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @primary_key {:id, :boolean, autogenerate: false, default: true}
  schema "second_factor_requirement" do
    field :starts_on, :date
    belongs_to :set_by, Person, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "The day the requirement starts, or nil while it is off."
  @spec starts_on() :: Date.t() | nil
  def starts_on, do: Repo.one(from r in __MODULE__, select: r.starts_on)

  @doc "The day the requirement starts, or nil while it is off, read under the row's lock."
  @spec locked_starts_on() :: Date.t() | nil
  def locked_starts_on do
    # Under a lock of its own: two changes at once read the day one after the other, and a row
    # that does not exist yet has no lock to take.
    _locked = Repo.query!("SELECT pg_advisory_xact_lock(hashtext('second_factor_requirement'))")
    starts_on()
  end

  @doc "When the requirement starts on `day`: 00:00 UTC."
  @spec starts_at(Date.t()) :: DateTime.t()
  def starts_at(%Date{} = day), do: DateTime.new!(day, ~T[00:00:00], "Etc/UTC")

  @doc "Whether the requirement that starts on `day` is in force at `now`."
  @spec in_force?(Date.t() | nil, DateTime.t()) :: boolean()
  def in_force?(nil, _now), do: false
  def in_force?(%Date{} = day, now), do: DateTime.compare(now, starts_at(day)) != :lt

  @doc "Sets the day the requirement starts to `day`, set by `person`."
  @spec put!(Date.t(), Person.t()) :: t()
  def put!(%Date{} = day, %Person{id: person_id}) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    Repo.insert!(
      %__MODULE__{
        id: true,
        starts_on: day,
        set_by_id: person_id,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [set: [starts_on: day, set_by_id: person_id, updated_at: now]],
      conflict_target: :id
    )
  end

  @doc "Turns the requirement off."
  @spec delete!() :: :ok
  def delete! do
    {_count, _rows} = Repo.delete_all(__MODULE__)
    :ok
  end
end

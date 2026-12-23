defmodule Ehos.Accounts.MailboxCode do
  @moduledoc """
  A code that a people manager gives a person in place of their mailbox, once, for one purpose
  (D-257): the old address of a change of email address that the person can no longer open, or
  the mailbox before a person's first second factor, where the installation sends no mail.
  EHOS shows the code once and keeps its hash; it works once, within an hour, and a newer code for
  the same person and purpose ends it. `Ehos.Accounts` gives and uses it.
  """

  use Ecto.Schema

  alias Ehos.Accounts.TypedCode

  # 10 symbols are about 49 bits, read out over a telephone as two groups of 5.
  @length 10
  @validity_in_minutes 60

  @typedoc "What a code may stand in for."
  @type purpose :: :email_change | :second_factor

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "person_mailbox_codes" do
    belongs_to :person, Ehos.Accounts.Person
    field :purpose, Ecto.Enum, values: [:email_change, :second_factor]
    field :code_hash, :binary, redact: true
    field :given_by_id, :binary_id
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The purposes a code may have."
  @spec purposes() :: [purpose()]
  def purposes, do: Ecto.Enum.values(__MODULE__, :purpose)

  @doc "How long a code works: minutes after it was given."
  @spec validity_in_minutes() :: pos_integer()
  def validity_in_minutes, do: @validity_in_minutes

  @doc """
  A new code for `person` and `purpose`, given by the principal `given_by_id` at `now`: the code as
  the people manager reads it out, `XXXXX-XXXXX`, and the row that keeps its hash.
  """
  @spec build(Ehos.Accounts.Person.t(), purpose(), Ecto.UUID.t() | nil, DateTime.t()) ::
          {String.t(), t()}
  def build(person, purpose, given_by_id, now) do
    code = TypedCode.random(@length)
    now = DateTime.truncate(now, :second)

    {TypedCode.grouped(code, 5),
     %__MODULE__{
       person_id: person.id,
       purpose: purpose,
       code_hash: TypedCode.hash(code),
       given_by_id: given_by_id,
       expires_at: DateTime.add(now, @validity_in_minutes, :minute),
       inserted_at: now
     }}
  end

  @doc """
  The hash of a code as a person typed it: case, spaces and dashes do not matter. `:error` for text
  that cannot be a code, which is then never looked up.
  """
  @spec typed_hash(term()) :: {:ok, binary()} | :error
  def typed_hash(typed), do: TypedCode.typed_hash(typed, @length)
end

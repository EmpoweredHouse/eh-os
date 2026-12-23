defmodule Ehos.Accounts.SecondFactor.RecoveryCode do
  @moduledoc """
  One of a person's recovery codes (D-257), which stands in for a second factor once. EHOS shows
  the codes once and keeps their hashes; a used code keeps the time it was used.
  """

  use Ecto.Schema

  alias Ehos.Accounts.TypedCode

  # 16 symbols are about 78 bits, so the hashes in a copy of the database give no code. They do not
  # depend on the key of the phones' secrets: they are the way back when that key is lost.
  @length 16
  @group 4

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "second_factor_recovery_codes" do
    belongs_to :person, Ehos.Accounts.Person
    field :code_hash, :binary, redact: true
    field :used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  A new code for `person`, made at `now`: the code as the person reads it, `XXXX-XXXX-XXXX-XXXX`,
  and the fields of the row that keeps its hash.
  """
  @spec build(Ehos.Accounts.Person.t(), DateTime.t()) :: {String.t(), map()}
  def build(person, now) do
    code = TypedCode.random(@length)

    {TypedCode.grouped(code, @group),
     %{
       id: Ecto.UUID.generate(),
       person_id: person.id,
       code_hash: TypedCode.hash(code),
       inserted_at: DateTime.truncate(now, :second)
     }}
  end

  @doc "The hash of a code as a person typed it, or `:error` for text that cannot be one."
  @spec typed_hash(term()) :: {:ok, binary()} | :error
  def typed_hash(typed), do: TypedCode.typed_hash(typed, @length)
end

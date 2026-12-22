defmodule Ehos.Accounts.MailboxCode do
  @moduledoc """
  A code that a people manager gives a person in place of their mailbox, once, for one purpose
  (D-257): today the old address of a change of email address that the person can no longer open.
  EHOS shows the code once and keeps its hash; it works once, within an hour, and a newer code for
  the same person and purpose ends it. `Ehos.Accounts` gives and uses it.
  """

  use Ecto.Schema

  # Without the letters and digits that read alike (I, L, O, U, 0, 1): 30 symbols, so 10 of them
  # are about 49 bits, read out over a telephone as two groups of 5.
  @alphabet ~c"ABCDEFGHJKMNPQRSTVWXYZ23456789"
  @length 10
  @validity_in_minutes 60

  @typedoc "What a code may stand in for."
  @type purpose :: :email_change

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "person_mailbox_codes" do
    belongs_to :person, Ehos.Accounts.Person
    field :purpose, Ecto.Enum, values: [:email_change]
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
    code = random_code()
    now = DateTime.truncate(now, :second)

    {String.slice(code, 0, 5) <> "-" <> String.slice(code, 5, 5),
     %__MODULE__{
       person_id: person.id,
       purpose: purpose,
       code_hash: hash(code),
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
  def typed_hash(typed) when is_binary(typed) and byte_size(typed) <= 64 do
    # Bytes, not characters: text that is not UTF-8 is refused like any other, never raised on.
    code =
      for <<byte <- String.upcase(typed, :ascii)>>, byte not in ~c"\s\t\r\n-",
        into: "",
        do: <<byte>>

    if byte_size(code) == @length and Enum.all?(:binary.bin_to_list(code), &(&1 in @alphabet)),
      do: {:ok, hash(code)},
      else: :error
  end

  def typed_hash(_typed), do: :error

  defp hash(code), do: :crypto.hash(:sha256, code)

  defp random_code, do: random_code([])

  defp random_code(symbols) when length(symbols) == @length, do: List.to_string(symbols)

  # A byte below 240 maps evenly onto the 30 symbols; a higher one is drawn again.
  defp random_code(symbols) do
    case :crypto.strong_rand_bytes(1) do
      <<byte>> when byte < 240 -> random_code([Enum.at(@alphabet, rem(byte, 30)) | symbols])
      _uneven -> random_code(symbols)
    end
  end
end

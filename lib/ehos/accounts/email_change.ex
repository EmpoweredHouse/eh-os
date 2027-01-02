defmodule Ehos.Accounts.EmailChange do
  @moduledoc """
  A change of a person's email address that waits for both mailboxes (D-257): the old address and
  the new one, the hash of the link mailed to each, and when each side was confirmed. A person has
  at most one; a new request replaces it. `Ehos.Accounts` makes, confirms and ends it.
  """

  use Ecto.Schema

  @hash_algorithm :sha256
  @rand_size 32

  @typedoc """
  What the console shows of a change: the change, the addresses, and which sides confirmed it. A
  code from a people manager names the change by its `id`, so that it confirms the one the person
  saw.
  """
  @type shown :: %{
          id: Ecto.UUID.t(),
          old_email: String.t(),
          new_email: String.t(),
          old_confirmed?: boolean(),
          new_confirmed?: boolean()
        }

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "person_email_changes" do
    belongs_to :person, Ehos.Accounts.Person
    field :old_email, :string
    field :new_email, :string
    field :old_token, :binary, redact: true
    field :new_token, :binary, redact: true
    field :old_confirmed_at, :utc_datetime
    field :new_confirmed_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  A change of `person`'s address to `new_email`, made at `now`, with the token of each link: the
  old mailbox's, then the new one's. The row keeps only their hashes.
  """
  @spec build(Ehos.Accounts.Person.t(), String.t(), DateTime.t()) ::
          {t(), %{old: String.t(), new: String.t()}}
  def build(person, new_email, now) do
    {old, old_hash} = token()
    {new, new_hash} = token()

    {%__MODULE__{
       person_id: person.id,
       old_email: person.email,
       new_email: new_email,
       old_token: old_hash,
       new_token: new_hash,
       inserted_at: DateTime.truncate(now, :second)
     }, %{old: old, new: new}}
  end

  @doc "The hash a row keeps of a link's token, or `:error` for one that is not Base64."
  @spec hash(String.t()) :: {:ok, binary()} | :error
  def hash(token) when is_binary(token) do
    with {:ok, decoded} <- Base.url_decode64(token, padding: false),
         do: {:ok, :crypto.hash(@hash_algorithm, decoded)}
  end

  @doc "Which mailbox the link with `hash` was mailed to, or `nil` for neither."
  @spec mailbox(t(), binary()) :: :old | :new | nil
  def mailbox(%__MODULE__{old_token: hash}, hash), do: :old
  def mailbox(%__MODULE__{new_token: hash}, hash), do: :new
  def mailbox(%__MODULE__{}, _hash), do: nil

  @doc "Whether both mailboxes confirmed the change."
  @spec confirmed?(t()) :: boolean()
  def confirmed?(%__MODULE__{old_confirmed_at: %DateTime{}, new_confirmed_at: %DateTime{}}),
    do: true

  def confirmed?(%__MODULE__{}), do: false

  @doc "What the console shows of `change`."
  @spec shown(t()) :: shown()
  def shown(%__MODULE__{} = change),
    do: %{
      id: change.id,
      old_email: change.old_email,
      new_email: change.new_email,
      old_confirmed?: not is_nil(change.old_confirmed_at),
      new_confirmed?: not is_nil(change.new_confirmed_at)
    }

  defp token do
    token = :crypto.strong_rand_bytes(@rand_size)
    {Base.url_encode64(token, padding: false), :crypto.hash(@hash_algorithm, token)}
  end
end

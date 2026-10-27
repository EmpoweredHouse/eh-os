defmodule Ehos.Mail.IdempotencyKey do
  @moduledoc """
  A workload's mail call named by an `Idempotency-Key` (D-147): the SHA-256 of its message as EHOS
  read it, in RFC 8785's form, when it began, and, once it ended, what each recipient came to,
  without the recipient, which a repeat takes from its own message. The relay's answer is kept as
  it wrote it, and may name an address. `results` is nil while the call sends.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id
  schema "mail_idempotency_keys" do
    field :workload_id, :binary_id, primary_key: true
    field :key, :string, primary_key: true
    field :digest, :binary
    field :results, {:array, :map}
    field :began_at, :utc_datetime_usec
  end
end

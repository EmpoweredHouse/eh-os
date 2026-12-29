defmodule Ehos.EiRecipients.Key do
  @moduledoc """
  One key of a recipient of the `ei` role (D-EI): the public half of an Ed25519 key pair EHOS
  generated, as a JWK, named by `kid`, its RFC 7638 thumbprint. The private half was answered once
  and is kept nowhere. A key signs nothing EHOS accepts once it is removed or past `not_after`.
  Its `id` is what the trace of a change by hand knows its row by (D-266).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          kid: String.t() | nil,
          recipient_id: Ecto.UUID.t() | nil,
          public_jwk: map() | nil,
          not_after: DateTime.t() | nil,
          added_by_id: Ecto.UUID.t() | nil,
          removed_at: DateTime.t() | nil,
          removed_by_id: Ecto.UUID.t() | nil,
          inserted_at: DateTime.t() | nil
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "ei_recipient_keys" do
    field :kid, :string
    field :recipient_id, :binary_id
    field :public_jwk, :map
    field :not_after, :utc_datetime
    field :added_by_id, :binary_id
    field :removed_at, :utc_datetime
    field :removed_by_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "Whether `key` still signs: not removed, and `now` before its `not_after`."
  @spec live?(t(), DateTime.t()) :: boolean()
  def live?(%__MODULE__{removed_at: nil, not_after: not_after}, now),
    do: DateTime.compare(now, not_after) == :lt

  def live?(%__MODULE__{}, _now), do: false
end

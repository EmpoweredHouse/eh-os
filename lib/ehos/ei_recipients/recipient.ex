defmodule Ehos.EiRecipients.Recipient do
  @moduledoc """
  A recipient of the `ei` role (D-EI): a reader outside the installation, such as EI, that reads
  what production applications export. It is a principal of its own, whose id this row shares
  (D-37), and its `client_id` is `recipient:<id>`. It is bound no role: it reads the views and
  fields the export documents in force export, and the domain feed of each application in force in
  production. Removing it marks it, and every key it has is refused at once.

  `pseudonym_generation` is 1 when it is added. Each new pseudonym key of the installation raises
  it (`Ehos.EiReads.PseudonymKey.renew/2`), so the recipient gets a new pseudonym for every
  identifier, and sees that it did.
  """

  use Ecto.Schema

  alias Ehos.EiRecipients.Key

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          name: String.t() | nil,
          pseudonym_generation: pos_integer(),
          created_by_id: Ecto.UUID.t() | nil,
          removed_at: DateTime.t() | nil,
          removed_by_id: Ecto.UUID.t() | nil,
          keys: [Key.t()] | Ecto.Association.NotLoaded.t(),
          inserted_at: DateTime.t() | nil
        }

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "ei_recipients" do
    field :name, :string
    field :pseudonym_generation, :integer, default: 1
    field :created_by_id, :binary_id
    field :removed_at, :utc_datetime
    field :removed_by_id, :binary_id
    has_many :keys, Key, foreign_key: :recipient_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The `client_id` a recipient signs its assertions as: `recipient:<id>`."
  @spec client_id(Ecto.UUID.t()) :: String.t()
  def client_id(id), do: "recipient:" <> id
end

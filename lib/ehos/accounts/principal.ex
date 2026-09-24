defmodule Ehos.Accounts.Principal do
  @moduledoc """
  Anything that can act and be held to it (D-31): in Stage 4 a person or an agent.

  Each kind has its own table whose primary key is the principal's id (D-37), so a
  `%Ehos.Accounts.Person{}` and its principal share one id. Role bindings, the audit record and a
  credential's `sub` name that id. A principal's kind never changes.
  """

  use Ecto.Schema

  @type kind :: :person | :agent
  @type t :: %__MODULE__{id: Ecto.UUID.t() | nil, kind: kind() | nil}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "principals" do
    field :kind, Ecto.Enum, values: [:person, :agent]

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

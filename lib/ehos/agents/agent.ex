defmodule Ehos.Agents.Agent do
  @moduledoc """
  A principal that decides what to do and acts for the person who owns it (ARCHITECTURE §4.3).

  Its id is its principal's (D-37), as a person's is. It never signs in, and in Stage 4 it has no
  credentials; it can be bound roles, never beyond what its owner holds (FM-18).
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Ehos.Accounts.Person

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "agents" do
    field :name, :string
    belongs_to :owner, Person

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "A changeset for a new agent's name. The id and the owner are set by `Ehos.Agents`."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(agent, attrs) do
    agent
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 80)
    # PostgreSQL refuses NUL and bytes that are not UTF-8, so such a name would crash the insert.
    |> validate_format(:name, ~r/\A\P{Cc}*\z/u, message: "cannot hold control characters")
    |> unique_constraint(:name,
      name: :agents_owner_id_name_index,
      message: "you have one already"
    )
  end
end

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
    |> validate_change(:name, &storable/2)
    |> validate_length(:name, max: 80)
    |> unique_constraint(:name,
      name: :agents_owner_id_name_index,
      message: "you have one already"
    )
  end

  # PostgreSQL refuses what the name's column cannot hold, and the insert would crash before the
  # decision is recorded (D-49): bytes that are not UTF-8, NUL, and more than 255 code points,
  # which 80 characters can be when each has marks. Validity is checked first, since a Unicode
  # pattern raises on bytes that are not UTF-8.
  @column_codepoints 255

  defp storable(:name, name) do
    cond do
      not String.valid?(name) -> [name: "must be UTF-8 text"]
      String.match?(name, ~r/\p{Cc}/u) -> [name: "cannot hold control characters"]
      length(String.codepoints(name)) > @column_codepoints -> [name: "is too long to store"]
      true -> []
    end
  end
end

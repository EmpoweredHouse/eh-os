defmodule Ehos.DataAccess.Tunnel do
  @moduledoc """
  One open tunnel of a database session through a data gateway's replica: the slot it holds among
  the session's three, from when the replica resolved it until it reports it closed or stops
  reporting it (D-149).
  """

  use Ecto.Schema

  alias Ehos.DataAccess.Session

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "data_session_tunnels" do
    belongs_to :session, Session
    field :replica, :string
    field :reported_at, :utc_datetime_usec
    field :as_of, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

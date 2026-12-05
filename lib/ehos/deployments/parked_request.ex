defmodule Ehos.Deployments.ParkedRequest do
  @moduledoc """
  A person's request about parked messages (D-216), committed with its decision and kept until
  the environment's object took it, so that a decision that rolls back reaches no cluster and a
  write the cluster did not take is tried again.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "parked_requests" do
    belongs_to :environment, Ehos.Environments.Environment
    field :action, Ecto.Enum, values: [:deliver, :drop]
    field :consumer, :string
    field :sequence, :integer
    field :parked_id, :string
    field :parked_at, :utc_datetime

    # Set by the database after the decision's lock, which orders an environment's requests.
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end

defmodule Ehos.Authority.Principal do
  @moduledoc """
  Anything that can act and be held to it (D-31): a person, an agent, an application's workload in
  an environment, an application's deployment identity, a trust of GitHub Actions in one
  repository, or a recipient of the `ei` role (D-EI); none of the last three can be bound a role.

  Each kind has its own table whose primary key is the principal's id (D-37), so a
  `%Ehos.Accounts.Person{}` and its principal share one id. Role bindings, the audit record and a
  credential's `sub` name that id. A principal's kind never changes.
  """

  use Ecto.Schema

  @type kind :: :person | :agent | :workload | :deployment_identity | :recipient
  @type t :: %__MODULE__{id: Ecto.UUID.t() | nil, kind: kind() | nil}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "principals" do
    field :kind, Ecto.Enum, values: [:person, :agent, :workload, :deployment_identity, :recipient]

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ehos.Authority.RoleBinding do
  @moduledoc """
  A principal, a role and a scope (D-31). Until applications exist (step 3) every binding's scope
  is the whole platform.

  `granted_by_id` is the principal who made the binding, or nil when the release command made it
  (D-37).
  """

  use Ecto.Schema

  alias Ehos.Accounts.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "role_bindings" do
    belongs_to :principal, Principal
    field :role, :string
    belongs_to :granted_by, Principal

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

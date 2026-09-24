defmodule Ehos.Authority.RoleBinding do
  @moduledoc """
  A principal, a role and a scope (D-31). The scope is the whole platform when both
  `application_id` and `environment_id` are empty, one application when only the first is set,
  and one application in one environment when both are. An application's role is only ever bound
  in one environment; the database refuses anything else (P-6).

  `granted_by_id` is the principal who made the binding, or nil when the release command made it
  (D-37).
  """

  use Ecto.Schema

  alias Ehos.Accounts.Principal
  alias Ehos.Applications.Application
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "role_bindings" do
    belongs_to :principal, Principal
    field :role, :string
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :granted_by, Principal

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

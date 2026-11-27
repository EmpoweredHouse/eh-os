defmodule Ehos.Authority.RoleBinding do
  @moduledoc """
  A principal, a role and a scope (D-31). The scope is the whole platform when both
  `application_id` and `environment_id` are empty, one application when only the first is set,
  and one application in one environment when both are. An application's role is only ever bound
  in one environment; the database refuses anything else (P-6).

  `granted_by_id` is the principal who made the binding, or nil when the release command made it.
  A binding a person made through their application (`Ehos.Grants`) also keeps `granted_under`, the
  role of theirs whose rule named it, and `granted_through_id`, the application's workload it came
  through, which is never removed (`Ehos.Workloads`).

  `expires_at` and `reason` are set on a role binding of `ehos.data_reader` or `ehos.data_writer`
  in a production environment, and on no other (D-203): when it ends, and why its binder gave it.

  `from_template_id` is the environment template whose role entry made the binding, when an
  ephemeral environment got it from there, and nil for any other.

  `sign_in_links_ended` is not stored: `Ehos.RoleBindings.bind/4` sets it on the binding it returns
  to the number of sign-in links the binding ended, of someone who had not joined.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.{Environment, Template}
  alias Ehos.Workloads.Workload

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "role_bindings" do
    belongs_to :principal, Principal
    field :role, :string
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :granted_by, Principal
    field :granted_under, :string
    belongs_to :granted_through, Workload
    belongs_to :from_template, Template
    field :expires_at, :utc_datetime
    field :reason, :string
    field :sign_in_links_ended, :integer, virtual: true, default: 0
    # D-203: set when a bind gave an existing role binding a new end and reason.
    field :extended, :boolean, virtual: true, default: false

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

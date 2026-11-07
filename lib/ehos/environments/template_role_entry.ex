defmodule Ehos.Environments.TemplateRoleEntry do
  @moduledoc """
  A role entry on an environment template (D-161): a person and a role of one application, which an
  ephemeral environment of that application made from the template binds when a version is first
  in force there. Set by a person who holds `ehos.role_binding.manage` over the application or the
  whole platform, who is kept as `set_by`, since their authority is checked again then.

  Written by `Ehos.TemplateEntries` from values it checked, so it has no changeset of its own; the
  unique index on the template, application, person and role is its one constraint.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Template

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "environment_template_role_entries" do
    belongs_to :template, Template
    belongs_to :application, Application
    belongs_to :person, Principal
    field :role, :string
    belongs_to :set_by, Principal

    timestamps(type: :utc_datetime)
  end
end

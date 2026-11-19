defmodule Ehos.Environments.TemplateServiceEntry do
  @moduledoc """
  A service entry on an environment template (D-188): one application, one utility service it may
  call, and one production environment, the source, whose version in force of the service an
  ephemeral environment of the application made from the template is to get a copy of. A later
  step of D-188 makes the copy; until then the entry is kept and copies nothing.

  Set by a person who holds `ehos.application.deploy` over the service, kept as `set_by`. Where the
  service's version in force in the source names hosts outside the installation, the application's
  side is a person who holds `ehos.release.approve` over the application, kept as
  `application_agreed_by`, with the hosts agreed to in `application_hosts`. Each setter's authority
  is to be checked again when the entry is used. `set_at` is when the service's side last set it;
  the application's side changes `updated_at` and leaves it.

  Written by `Ehos.TemplateEntries` from values it checked, so it has no changeset of its own; the
  unique index on the template, application and service is its one constraint.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.{Environment, Template}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "environment_template_service_entries" do
    belongs_to :template, Template
    belongs_to :application, Application
    belongs_to :service, Application
    belongs_to :source, Environment
    belongs_to :set_by, Principal
    field :set_at, :utc_datetime_usec
    belongs_to :application_agreed_by, Principal
    field :application_agreed_at, :utc_datetime_usec
    field :application_hosts, {:array, :string}, default: []

    timestamps(type: :utc_datetime_usec)
  end
end

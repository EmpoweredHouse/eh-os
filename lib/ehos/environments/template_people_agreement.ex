defmodule Ehos.Environments.TemplatePeopleAgreement do
  @moduledoc """
  A standing people agreement on an environment template (D-161): an application whose ephemeral
  environments made from the template get the agreement to read the people directory when a person
  deploys there. Set by a person who holds `ehos.people.manage` at the whole platform, kept as
  `agreed_by`, since their authority is checked again then. One per template and application.

  Written by `Ehos.TemplateEntries` from values it checked, so it has no changeset of its own.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Template

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "environment_template_people_agreements" do
    belongs_to :template, Template
    belongs_to :application, Application
    belongs_to :agreed_by, Principal

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ehos.People.Agreement do
  @moduledoc """
  A people manager's agreement that an application's workload in an environment may read the
  company's people (D-81). It is given only while a deployment of the application in force there
  asks, in its `ehos.yaml/v3`'s `needs.people`, and holds across its deployments there until it is
  withdrawn; it grants only while the active one still asks.

  A withdrawal sets `withdrawn_at` and keeps the row, so a later deployment reads that it was
  withdrawn; agreeing again clears it. `from_template_id` is the environment template an ephemeral
  environment got it from (D-161, rule 6), nil for one a people manager gave there; it grants only
  while the active deployment was made by a person, not through a deployment identity.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.{Environment, Template}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "people_agreements" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :agreed_by, Principal
    belongs_to :from_template, Template
    field :withdrawn_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

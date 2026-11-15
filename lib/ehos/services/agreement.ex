defmodule Ehos.Services.Agreement do
  @moduledoc """
  A service agreement (D-175): that one application, in one environment, may call one utility
  service there. Given by a person who may deploy the service there, only while a deployment of
  the application in force there asks for it in its `ehos.yaml`'s `needs.services`; it holds across
  the deployments of both until it is withdrawn, and only while a deployment of the application in
  force there still asks.

  A withdrawal sets `withdrawn_at` and keeps the row; agreeing again clears it, with the person who
  agreed and the time.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "service_agreements" do
    belongs_to :service, Application
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :agreed_by, Principal
    field :withdrawn_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule Ehos.Services.Agreement do
  @moduledoc """
  A service agreement (D-175): that one application, in one environment, may call one utility
  service there. Given by a person who may deploy the service there, only while a deployment of
  the application in force there asks for it in its `ehos.yaml`'s `needs.services`; it holds across
  the deployments of both until it is withdrawn, and only while a deployment of the application in
  force there still asks.

  A withdrawal sets `withdrawn_at` and keeps the row; agreeing again clears it, with the person who
  agreed and the time.

  Where the utility service's version in force there names a host outside, it holds only once the
  application's side has agreed to those hosts: `application_agreed_by` and `application_agreed_at`,
  a person who holds `ehos.release.approve` for the application there, or the approver of a
  promotion that added hosts, and `application_hosts`, each `host:port` agreed to. Withdrawing the
  application's side clears them, and so does giving the service agreement again after a
  withdrawal.

  `from_template` is the environment template whose service entry gave it, in a pull request
  preview (D-188); nil for one a person gave.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.{Environment, Template}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "service_agreements" do
    belongs_to :service, Application
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :agreed_by, Principal
    field :withdrawn_at, :utc_datetime_usec
    belongs_to :application_agreed_by, Principal
    belongs_to :from_template, Template
    field :application_agreed_at, :utc_datetime_usec
    field :application_hosts, {:array, :string}, default: []

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

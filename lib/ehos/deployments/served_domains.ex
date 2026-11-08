defmodule Ehos.Deployments.ServedDomains do
  @moduledoc """
  The mapped domains of one application in one environment, as the deployments serve them (D-155;
  #1371): `domains`, the `spec.domains` the governance plane writes into each `EhosDeployment`
  there, beside the recorded decision's spec; and what the operator last reported, `reported`, its
  `status.domains`, and `available`, the domains of `status.lastAvailable`, the last spec whose
  rollout completed.

  `Ehos.Domains` writes `domains`, and the deployments' poller the other two.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "served_domains" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    field :domains, {:array, :map}, default: []
    field :reported, {:array, :map}, default: []
    field :available, {:array, :map}, default: []

    timestamps(type: :utc_datetime_usec)
  end
end

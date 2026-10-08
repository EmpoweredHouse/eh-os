defmodule Ehos.Workloads.Workload do
  @moduledoc """
  An application's workload in one environment, as a principal (D-81): what it reads of EHOS is
  recorded as its own. It holds nothing a role could give it: it can be bound none, and what it
  reads is decided by a people manager's agreement (`Ehos.People.Agreements`).
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  # D-37: the id is its principal's, set by Ehos.Workloads when both are inserted.
  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "workloads" do
    belongs_to :application, Application
    belongs_to :environment, Environment

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

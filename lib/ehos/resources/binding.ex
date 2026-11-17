defmodule Ehos.Resources.Binding do
  @moduledoc """
  Which resource satisfies a kind of need in an environment (D-54).

  With no application, it is the environment's default for that kind. With one, it is that
  application's own binding there, which overrides the default and carries the schema's name,
  `ehos_<application>_<environment>` (D-63), derived once and kept. Once a deployment has used a binding
  (`used_at`), it does not move. `data_ready_at` is when a deployment of it first had its data
  ready, which each later deployment says (D-170).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Application
  alias Ehos.Environments.Environment
  alias Ehos.Resources.Resource

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "resource_bindings" do
    belongs_to :environment, Environment
    field :kind, :string
    belongs_to :resource, Resource
    belongs_to :application, Application
    field :schema, :string
    field :used_at, :utc_datetime
    field :data_ready_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc false
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(binding, attrs) do
    binding
    |> change(attrs)
    |> unique_constraint(:kind, name: :resource_bindings_default_index)
    |> unique_constraint(:application_id, name: :resource_bindings_application_index)
    |> unique_constraint(:schema, message: "is another binding's schema")
    |> check_constraint(:schema, name: :schema_fits_its_roles)
  end
end

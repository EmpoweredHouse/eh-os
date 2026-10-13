defmodule Ehos.Environments.TemplateBinding do
  @moduledoc """
  The resource a template gives an environment made from it as its default for a kind of need
  (D-98, D-54): copied to the environment's own default binding when it is made, so a later change
  here never moves a binding a deployment has used. Always a resource serving non-production
  (D-57), since only ephemeral environments are made from a template.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Environments.Template
  alias Ehos.Resources.Resource

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "environment_template_bindings" do
    belongs_to :template, Template
    field :kind, :string
    belongs_to :resource, Resource

    timestamps(type: :utc_datetime)
  end

  @doc false
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(binding, attrs) do
    binding
    |> change(attrs)
    |> unique_constraint([:template_id, :kind])
  end
end

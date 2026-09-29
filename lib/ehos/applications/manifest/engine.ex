defmodule Ehos.Applications.Manifest.Engine do
  @moduledoc "The generator that wrote an application manifest, when one did."

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    field :name, :string
    field :version, :string
  end

  @doc false
  @spec changeset(t(), map(), String.t()) :: Ecto.Changeset.t()
  def changeset(engine, params, schema) do
    engine
    |> cast(params, [:name, :version])
    |> Strict.refuse_unknown(params, ~w(name version), schema)
    |> validate_required([:name, :version])
  end
end

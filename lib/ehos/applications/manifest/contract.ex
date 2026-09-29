defmodule Ehos.Applications.Manifest.Contract do
  @moduledoc "A contract an application manifest was generated from, with its version and digest."

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    field :name, :string
    field :version, :string
    field :digest, :string
  end

  @doc false
  @spec changeset(t(), map(), String.t()) :: Ecto.Changeset.t()
  def changeset(contract, params, schema) do
    contract
    |> cast(params, [:name, :version, :digest])
    |> Strict.refuse_unknown(params, ~w(name version digest), schema)
    |> validate_required([:name, :version, :digest])
  end
end

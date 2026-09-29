defmodule Ehos.Applications.Manifest.Role do
  @moduledoc """
  A role in an application manifest: a named set of the same manifest's capabilities, which EHOS
  binds to principals (D-31).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    field :name, :string
    field :label, :string
    field :capabilities, {:array, :string}
  end

  @doc false
  @spec changeset(t(), map(), String.t() | nil, MapSet.t(String.t())) :: Ecto.Changeset.t()
  def changeset(role, params, application, declared) do
    role
    |> cast(params, [:name, :label, :capabilities])
    |> Strict.refuse_unknown(params, ~w(name label capabilities))
    |> validate_required([:name, :label, :capabilities])
    |> validate_name(application)
    |> validate_length(:capabilities, min: 1)
    |> Strict.refuse_null(:capabilities)
    |> Strict.validate_unique(:capabilities)
    |> validate_change(:capabilities, fn :capabilities, capabilities ->
      for capability <- capabilities,
          is_binary(capability) and not MapSet.member?(declared, capability) do
        {:capabilities, "names #{capability}, which this manifest does not declare"}
      end
    end)
  end

  defp validate_name(changeset, nil), do: changeset

  defp validate_name(changeset, application) do
    format = ~r/\A#{Regex.escape(application)}\.[a-z][a-z0-9_]*\z/

    validate_format(changeset, :name, format,
      message: "must be #{application}.<name>, in lowercase letters, digits and underscores"
    )
  end
end

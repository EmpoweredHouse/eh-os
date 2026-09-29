defmodule Ehos.Applications.Manifest.Capability do
  @moduledoc """
  A capability in an application manifest: a declared command, named `<application>.<command>`
  (D-15, D-32).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @identifier ~r/\A[a-z][a-z0-9_]*\z/

  @primary_key false
  embedded_schema do
    field :name, :string
    field :command, :string
    field :label, :string
    field :process, :string
    field :principals, {:array, :string}
  end

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(capability, params, application, schema) do
    capability
    |> cast(params, [:name, :command, :label, :process, :principals])
    |> Strict.refuse_unknown(params, ~w(name command label process principals), schema)
    |> validate_required([:name, :command, :label, :principals])
    |> validate_format(:command, @identifier,
      message: "must be lowercase letters, digits and underscores, starting with a letter"
    )
    |> Strict.if_field_valid(:command, &validate_length(&1, :command, max: Strict.max_name()))
    |> validate_name(application)
    |> validate_length(:principals, min: 1)
    |> Strict.refuse_null(:principals)
    |> Strict.validate_each_format(:principals, @identifier, "is not a principal kind")
    |> Strict.if_field_valid(
      :principals,
      &Strict.validate_each_length(&1, :principals, "a kind", Strict.max_name())
    )
    |> Strict.validate_unique(:principals)
  end

  # The name repeats the command under the application's namespace, and nothing else (C-2). It is
  # checked only against a valid command, which the refusal then repeats.
  defp validate_name(changeset, application) do
    command = if Strict.field_valid?(changeset, :command), do: get_field(changeset, :command)

    validate_change(changeset, :name, fn :name, name ->
      if application && command && name != "#{application}.#{command}" do
        [name: "must be #{application}.#{command}: the application's namespace and the command"]
      else
        []
      end
    end)
  end
end

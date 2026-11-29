defmodule Ehos.Applications.Manifest.PublishedField do
  @moduledoc """
  A field of an integration event an application publishes, in `offers.publishes[].fields` from
  `ehos.manifest/v10` (D-41): its name, and its type as the library writes it. EHOS compares and
  shows a type, and does not read it, so a field retyped is another authority.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  # A field's name is a field of an event in the library, an atom in snake_case.
  @identifier ~r/\A[a-z][a-z0-9_]*\z/
  # Printable ASCII, no space at either end: a type such as `{:list, :id}` written as text.
  @type_format ~r/\A[!-~](?:[ -~]*[!-~])?\z/
  @max_type 255

  @primary_key false
  embedded_schema do
    field :name, :string
    field :type, :string
  end

  @doc "The longest a field's type may be, in characters."
  @spec max_type() :: pos_integer()
  def max_type, do: @max_type

  @doc false
  @spec changeset(t(), map(), String.t()) :: Ecto.Changeset.t()
  def changeset(published_field, params, schema) do
    published_field
    |> cast(params, [:name, :type])
    |> Strict.refuse_unknown(params, ~w(name type), schema)
    |> validate_required([:name, :type])
    |> validate_format(:name, @identifier,
      message: "must be lowercase letters, digits and underscores, starting with a letter"
    )
    |> Strict.if_field_valid(:name, &validate_length(&1, :name, max: Strict.max_name()))
    |> validate_length(:type, max: @max_type)
    |> Strict.if_field_valid(
      :type,
      &validate_format(&1, :type, @type_format,
        message: "must be printable ASCII characters, with no space at either end"
      )
    )
  end
end

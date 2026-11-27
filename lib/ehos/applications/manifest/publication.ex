defmodule Ehos.Applications.Manifest.Publication do
  @moduledoc """
  An integration event an application publishes, in `offers.publishes` from `ehos.manifest/v10`
  (D-41): its versioned name under the application's own, the fields it carries with their types,
  and the fields that make two deliveries one fact (`idempotent_on`). `mix ehos_contract.manifest`
  writes it from a contract's `publish`. It is authority: what leaves the application, and with
  which fields, is approved for it in each environment.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.{PublishedField, Strict}

  @type t :: %__MODULE__{}

  @max_fields 100

  @primary_key false
  embedded_schema do
    field :name, :string
    embeds_many :fields, PublishedField
    field :idempotent_on, {:array, :string}
  end

  @doc "The most fields a publication may carry."
  @spec max_fields() :: pos_integer()
  def max_fields, do: @max_fields

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(publication, params, application, schema) do
    params = Strict.as_the_schema_has_them(params, arrays: ~w(fields), objects: [])

    publication
    |> cast(params, [:name, :idempotent_on])
    |> Strict.refuse_unknown(params, ~w(name fields idempotent_on), schema)
    |> validate_required([:name])
    |> Strict.validate_event_name(:name, application)
    |> cast_embed(:fields, with: &PublishedField.changeset(&1, &2, schema))
    |> validate_fields_given(params)
    |> Strict.validate_unique_names(:fields)
    |> validate_at_most(:fields, @max_fields, "fields")
    |> Strict.refuse_null(:idempotent_on)
    |> Strict.validate_unique(:idempotent_on)
    |> validate_carried()
  end

  # An event may carry no field, so `[]` is given; Ecto's `required` would refuse it as missing.
  defp validate_fields_given(changeset, %{"fields" => _given}), do: changeset

  defp validate_fields_given(changeset, _params),
    do:
      add_error(
        changeset,
        :fields,
        "is required: the fields the event carries, which may be none"
      )

  defp validate_at_most(changeset, field, max, what) do
    case changeset |> get_field(field) |> length() do
      count when count > max ->
        add_error(changeset, field, "lists #{count} #{what}; at most #{max} are accepted")

      _count ->
        changeset
    end
  end

  # D-04: the fields that make two deliveries one fact are among those the event carries.
  defp validate_carried(changeset) do
    carried = changeset |> get_field(:fields) |> MapSet.new(& &1.name)

    validate_change(changeset, :idempotent_on, fn :idempotent_on, names ->
      for name <- names,
          is_binary(name) and not MapSet.member?(carried, name),
          do: {:idempotent_on, "names #{name}, which the publication does not carry"}
    end)
  end
end

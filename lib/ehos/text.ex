defmodule Ehos.Text do
  @moduledoc """
  Whether a string is text PostgreSQL can hold (FM-21).

  PostgreSQL refuses a NUL (U+0000) and bytes that are not UTF-8, in a column, in a `jsonb`
  document and in a query's parameter alike, with an error that would end a decision before its
  refusal is recorded (D-39). A form, an event or a page's path can send a NUL (`%00`,
  `\\u0000`), and a path, which is decoded without checking UTF-8, bytes that are not UTF-8 (`%FF`),
  as can a caller of a context such as the release command. So a changeset refuses them with a
  message, and a lookup treats them as naming nothing, before they reach the database.
  """

  import Ecto.Changeset

  @doc "Whether `value` is a string of UTF-8 without a NUL."
  @spec storable?(term()) :: boolean()
  def storable?(value) when is_binary(value),
    do: String.valid?(value) and not String.contains?(value, <<0>>)

  def storable?(_value), do: false

  @doc "Refuses a change of `field` that is not `storable?/1`."
  @spec validate_storable(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_storable(changeset, field) do
    validate_change(changeset, field, fn field, value ->
      if storable?(value), do: [], else: [{field, "must be UTF-8 text without a NUL character"}]
    end)
  end
end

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

  @doc """
  Whether every string in `value` is `storable?/1`: a map's keys and values, a list's elements and
  a struct's fields (a `Plug.Upload`), at any depth. Anything that is not a string is left alone,
  so a request's parameters or a decoded document can be checked whole (D-49).
  """
  @spec all_storable?(term()) :: boolean()
  def all_storable?(value), do: all_storable_left?([value])

  # Tail-recursive over a list of what is left: a body of 8 MB can nest millions of levels deep,
  # and the walk must not cost a stack frame for each.
  defp all_storable_left?([]), do: true

  defp all_storable_left?([text | rest]) when is_binary(text),
    do: storable?(text) and all_storable_left?(rest)

  defp all_storable_left?([list | rest]) when is_list(list), do: all_storable_left?(list ++ rest)

  defp all_storable_left?([%_{} = struct | rest]),
    do: all_storable_left?([Map.from_struct(struct) | rest])

  defp all_storable_left?([map | rest]) when is_map(map),
    do: all_storable_left?(:maps.fold(fn key, value, left -> [key, value | left] end, rest, map))

  defp all_storable_left?([_other | rest]), do: all_storable_left?(rest)

  @doc "Refuses a change of `field` that is not `storable?/1`."
  @spec validate_storable(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_storable(changeset, field) do
    validate_change(changeset, field, fn field, value ->
      if storable?(value), do: [], else: [{field, "must be UTF-8 text without a NUL character"}]
    end)
  end
end

defmodule Ehos.Text do
  @moduledoc """
  Says whether a string is text PostgreSQL can hold (FM-21).

  PostgreSQL refuses a NUL (U+0000) and bytes that are not UTF-8, in a column, in a `jsonb`
  document and in a query's parameter alike, with an error that would end a decision before its
  refusal is recorded (D-39). What a request sends is checked where it enters, by
  `EhosWeb.StorableText`, and a manifest, read from its bytes, where it is decoded (D-49); a row's
  `details` are kept writable by `Ehos.Audit`.
  """

  use Boundary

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

  @doc """
  `text` cut to at most `max` code points, the last of them `…` when it was cut. It is cut by code
  points, not graphemes: one grapheme can hold any number of them. Only valid UTF-8 is expected;
  anything else is cut at its first invalid byte.
  """
  @spec cut(String.t(), pos_integer()) :: String.t()
  def cut(text, max) when is_binary(text) and is_integer(max) and max > 0 do
    if leading_bytes(text, max, 0) == byte_size(text),
      do: text,
      else: binary_part(text, 0, leading_bytes(text, max - 1, 0)) <> "…"
  end

  defp leading_bytes(<<char::utf8, rest::binary>>, left, bytes) when left > 0,
    do: leading_bytes(rest, left - 1, bytes + byte_size(<<char::utf8>>))

  defp leading_bytes(_rest, _left, bytes), do: bytes

  # D-75: a label is what a person reads before granting authority, so it is one line of at most
  # 256 characters, counted as a person sees them, and at most 2048 bytes, since one character a
  # person sees can be built of any number of combining marks: eight bytes each, which a flag, an
  # emoji with a skin tone and the Indic scripts fit. It holds no control or format character, line
  # or paragraph separator or private-use code point: nothing that reorders, hides or joins the
  # text around it, or draws as whatever a font makes of it. D-80 holds a person's name to it.
  # D-220: nor a character Unicode says a font may draw as nothing, such as a variation selector,
  # but one U+FE0F right after a character that is not a space, which draws it as an emoji. A code point
  # Unicode has not assigned stays accepted, as D-75 says why, but in the ranges Unicode keeps for
  # characters a font may draw as nothing.
  @max_label 256
  @max_label_bytes 2048
  # The two branches never match the same character, so a refusal backtracks in linear time.
  @label_characters ~r/\A(?:[^\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{DI}\p{Zs}]\x{FE0F}?|\p{Zs})*\z/u

  @doc """
  Validates `field` of `changeset` as a label (D-75): one line of at most 256 characters and 2048
  bytes, with no control, format, separator or private-use character, and no character a font may
  draw as nothing but one U+FE0F after a character that is not a space (D-220). A value gets one
  reason.
  """
  @spec validate_label(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_label(changeset, field) do
    changeset
    |> Ecto.Changeset.validate_length(field, max: @max_label_bytes, count: :bytes)
    |> if_field_valid(
      field,
      &Ecto.Changeset.validate_format(&1, field, @label_characters,
        message:
          "must hold no control, format, separator or private-use character, and none a font " <>
            "may draw as nothing, such as a line break, a direction mark or a variation selector"
      )
    )
    |> if_field_valid(field, &Ecto.Changeset.validate_length(&1, field, max: @max_label))
  end

  @doc "A label is at most this many characters (D-75)."
  @spec max_label() :: pos_integer()
  def max_label, do: @max_label

  @doc """
  Why `text` is not a label (D-75), as `validate_label/2` would refuse it, or `nil` when it is one:
  for text that arrives in a document rather than a changeset.
  """
  @spec label_refusal(String.t()) :: String.t() | nil
  def label_refusal(text) do
    cond do
      byte_size(text) > @max_label_bytes ->
        "is #{byte_size(text)} bytes; at most #{@max_label_bytes} are accepted"

      not Regex.match?(@label_characters, text) ->
        "holds a control, format, separator or private-use character, or one a font may draw " <>
          "as nothing, such as a line break, a direction mark or a variation selector"

      String.length(text) > @max_label ->
        "is #{String.length(text)} characters; at most #{@max_label} are accepted"

      true ->
        nil
    end
  end

  # What a person reading text may not see: a control character but a tab and a line feed, a
  # format, separator or private-use character, and, as D-220 says, one Unicode says a font may draw
  # as nothing, such as a variation selector or a Hangul filler. U+FE0F is seen right after a
  # character that is not a space, which it draws as an emoji; at the start, after a space or after
  # another U+FE0F it draws nothing. An unassigned code point is counted too, as the assistant
  # document refuses it: a label accepts one, since PCRE's Unicode can be older than a font's
  # (D-220). Each branch matches one character, so a match is linear.
  @hidden ~r/(?!\x{FE0F})[\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{Cn}\p{DI}]|(?![\t\n])\p{Cc}|(?<![^\s\x{FE0F}])\x{FE0F}/u

  @doc """
  Whether `text` holds a character a person may not see: a control character but a tab and a line
  feed, a format, separator, private-use or unassigned character, or one a font may draw as nothing
  (D-220), but one U+FE0F right after a character that is not a space.
  """
  @spec hidden?(String.t()) :: boolean()
  def hidden?(text) when is_binary(text), do: Regex.match?(@hidden, text)

  @doc """
  `text` with each character `hidden?/1` finds replaced by what `shown` makes of its code point,
  so that a person sees the value as it is, not one that only looks like it.

      iex> Ehos.Text.show_hidden("main\\u{FE00}", &"<U+\#{Integer.to_string(&1, 16)}>")
      "main<U+FE00>"
  """
  @spec show_hidden(String.t(), (non_neg_integer() -> String.t())) :: String.t()
  def show_hidden(text, shown) when is_binary(text),
    do: Regex.replace(@hidden, text, fn <<code::utf8>> -> shown.(code) end)

  @doc "Runs `validate` only while `field` has no error, so a value gets one reason, not two."
  @spec if_field_valid(Ecto.Changeset.t(), atom(), (Ecto.Changeset.t() -> Ecto.Changeset.t())) ::
          Ecto.Changeset.t()
  def if_field_valid(changeset, field, validate) do
    if Keyword.has_key?(changeset.errors, field), do: changeset, else: validate.(changeset)
  end
end

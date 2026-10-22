defmodule Ehos.JsonSchema do
  @moduledoc """
  A JSON Schema as JSV should build it, so that its `pattern`s mean what JSON Schema says (#893).

  A `pattern` is an ECMA-262 regular expression, where `$` ends the text. JSV compiles it with
  PCRE, where `$` also matches just before a final line break, so `^[a-z]+$` takes `"office\\n"`.
  `ecma/1` rewrites each such `$` as `\\z`, which ends the text in PCRE too, before JSV builds the
  schema. The schema a reason quotes stays as it is written.
  """

  @doc """
  `schema` with every `$` that ends the text in one of its `pattern`s, at any depth, written as
  `\\z`; a `$` escaped or in a character class is a dollar sign and stays.
  """
  @spec ecma(term()) :: term()
  def ecma(%{} = schema) do
    Map.new(schema, fn
      {"pattern", pattern} when is_binary(pattern) -> {"pattern", anchor(pattern, <<>>, false)}
      {key, value} -> {key, ecma(value)}
    end)
  end

  def ecma(list) when is_list(list), do: Enum.map(list, &ecma/1)
  def ecma(value), do: value

  # The flag is whether the walk is inside a character class, `[…]`, where only `\` and `]` mean
  # anything to it.
  defp anchor(<<?\\, char::utf8, rest::binary>>, acc, class),
    do: anchor(rest, <<acc::binary, ?\\, char::utf8>>, class)

  defp anchor(<<?[, rest::binary>>, acc, false), do: anchor(rest, <<acc::binary, ?[>>, true)
  defp anchor(<<?], rest::binary>>, acc, true), do: anchor(rest, <<acc::binary, ?]>>, false)
  defp anchor(<<?$, rest::binary>>, acc, false), do: anchor(rest, <<acc::binary, "\\z">>, false)

  defp anchor(<<char::utf8, rest::binary>>, acc, class),
    do: anchor(rest, <<acc::binary, char::utf8>>, class)

  defp anchor(<<>>, acc, _class), do: acc
end

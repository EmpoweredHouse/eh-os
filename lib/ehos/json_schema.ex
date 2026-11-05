defmodule Ehos.JsonSchema do
  @moduledoc """
  A JSON Schema as JSV should build it, so that its `pattern`s mean what JSON Schema says (#893).

  A `pattern` is an ECMA-262 regular expression, where `$` ends the text. JSV compiles it with
  PCRE, where `$` also matches just before a final line break, so `^[a-z]+$` takes `"office\\n"`.
  `ecma/1` rewrites each such `$` as `\\z`, which ends the text in PCRE too, before JSV builds the
  schema. The schema stays as it is written, and so does what `Ehos.Applications.EhosYaml`'s
  reasons quote of it; JSV's own message, which a graph document's reason gives, shows the `\\z`.
  """

  use Boundary

  # What these hold is data, not schemas: a `pattern` in it is a value and stays as written.
  @data ~w(const enum default examples)
  # These map names to schemas: a property named `pattern` or `default` is a schema like another.
  @named ~w(properties $defs definitions dependentSchemas)

  @doc """
  `schema` with every `$` that ends the text in one of its `pattern`s and `patternProperties`'
  names, at any depth, written as `\\z`; a `$` escaped or in a character class is a dollar sign
  and stays, and so is what `const`, `enum`, `default` and `examples` hold.
  """
  @spec ecma(term()) :: term()
  def ecma(%{} = schema) do
    Map.new(schema, fn
      {"pattern", pattern} when is_binary(pattern) ->
        {"pattern", anchor(pattern, <<>>, false)}

      {"patternProperties", %{} = properties} ->
        {"patternProperties",
         Map.new(properties, fn {pattern, value} ->
           {anchor(pattern, <<>>, false), ecma(value)}
         end)}

      {key, %{} = schemas} when key in @named ->
        {key, Map.new(schemas, fn {name, value} -> {name, ecma(value)} end)}

      {key, value} when key in @data ->
        {key, value}

      {key, value} ->
        {key, ecma(value)}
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

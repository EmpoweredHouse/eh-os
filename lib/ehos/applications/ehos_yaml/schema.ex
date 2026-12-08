defmodule Ehos.Applications.EhosYaml.Schema do
  @moduledoc false
  # D-51: a version of `ehos.yaml` is its JSON Schema, validated with JSV. What JSV finds is said
  # again in EHOS's words, each reason at the path of the value it is about, because JSV's own
  # messages quote the schema ("does not conform to pattern …") and report every enclosing object
  # as well.
  #
  # A reason is chosen by the kind of what failed, with the values the schema gives there. A
  # version may give its own words for a place in its schema, by the location JSV reports it at,
  # for every kind but a wrong type: for a key that place requires and the file lacks, for a key
  # it refuses outright, and for a value it holds to a rule.

  alias Ehos.Applications.EhosYaml.Path

  @type error :: %{path: Path.t(), line: nil, message: String.t()}

  # What failed inside a value is reported there; these report it again at every value around it.
  @enclosing [:properties, :items, :additionalProperties, :"$ref", :allOf]

  # Built with each pattern's `$` ending the text, as JSON Schema means it (#893).
  @spec build!(map()) :: JSV.Root.t()
  def build!(schema), do: schema |> Ehos.JsonSchema.ecma() |> JSV.build!()

  # A failure JSV reports only because one inside it failed; it gives no reason of its own. An
  # `allOf` is not one: it carries what failed inside it.
  @wrapping @enclosing -- [:allOf]

  # `most:` bounds the failures that are said, for a caller that keeps only so many reasons: JSV's
  # account of each costs, and a document wrong in every value has tens of thousands (#2050).
  @spec validate(term(), JSV.Root.t(), map(), %{String.t() => String.t()}, [
          {:most, pos_integer()}
        ]) ::
          {:ok, term()} | {:error, [error()]}
  def validate(data, root, schema, words, opts \\ []) do
    case JSV.validate(data, root) do
      {:ok, valid} ->
        {:ok, valid}

      {:error, error} ->
        reasons =
          error.errors
          |> Enum.reject(&(&1.kind in @wrapping))
          |> Enum.take(Keyword.get(opts, :most, length(error.errors)))
          |> JSV.normalize_error()
          |> Map.fetch!(:details)
          |> Enum.flat_map(&reasons(&1, data, schema, words))
          |> Enum.uniq()

        {:error, reasons}
    end
  end

  defp reasons(unit, data, schema, words) do
    path = Path.from_pointer(unit.instanceLocation, data)
    here = resolve(schema, unit.schemaLocation)
    own = Map.get(words, unit.schemaLocation)

    Enum.flat_map(unit.errors, fn
      # What a schema's `then` or `allOf` refuses is said by what failed inside it; the `if` that
      # held is listed with it, and failed nothing.
      %{kind: kind, details: details} when kind in [:"if/then", :allOf] ->
        details
        |> Enum.reject(& &1.valid)
        |> Enum.flat_map(&reasons(&1, data, schema, words))

      %{kind: kind, message: message} ->
        cond do
          kind in @enclosing -> []
          kind == :required -> missing(here, value_at(data, path), path, own || "is required")
          # A value of the wrong type is told its type: a version written as 16, a number, is
          # not told that 16 is an example of what it should be.
          own != nil and kind != :type -> [error(path, own)]
          kind == :boolean_schema -> [error(path, unknown(unit.evaluationPath, schema, message))]
          true -> [error(path, reason(kind, here, message))]
        end
    end)
  end

  # Each missing key is reported where it should be.
  defp missing(%{"required" => required}, %{} = present, path, message) do
    for key <- required, not Map.has_key?(present, key), do: error(path ++ [key], message)
  end

  defp missing(_here, _present, _path, _message), do: []

  # `additionalProperties: false` is the one schema of `false` a version has: a key it does not
  # know.
  defp unknown(evaluation_path, schema, message) do
    if String.ends_with?(evaluation_path, "/additionalProperties"),
      do: "is not a field of #{schema["title"]}",
      else: message
  end

  defp reason(:type, %{"type" => type}, _message), do: "must be #{a(type)}"
  defp reason(:const, %{"const" => value}, _message), do: "must be #{value}"
  defp reason(:enum, %{"enum" => values}, _message), do: "must be #{Enum.join(values, " or ")}"
  defp reason(:pattern, %{"pattern" => pattern}, _message), do: "must match #{pattern}"
  defp reason(:minimum, %{"minimum" => min}, _message), do: "must be at least #{min}"
  defp reason(:maximum, %{"maximum" => max}, _message), do: "must be at most #{max}"

  defp reason(:minLength, %{"minLength" => min}, _message),
    do: "must be at least #{min} #{characters(min)} long"

  defp reason(:maxLength, %{"maxLength" => max}, _message),
    do: "must be at most #{max} #{characters(max)} long"

  defp reason(:minItems, %{"minItems" => min}, _message), do: "must list at least #{min}"
  defp reason(:maxItems, %{"maxItems" => max}, _message), do: "must list at most #{max}"
  defp reason(_kind, _here, message), do: message

  defp a("object"), do: "a mapping of keys to values"
  defp a("array"), do: "a list"
  defp a("string"), do: "a string"
  defp a("integer"), do: "an integer"
  defp a("boolean"), do: "true or false"
  defp a(type), do: "of type #{type}"

  defp characters(1), do: "character"
  defp characters(_count), do: "characters"

  # The schema's own locations: `#`, `#/$defs/port`, `#/properties/application/not`.
  defp resolve(schema, "#" <> pointer) do
    pointer
    |> String.split("/", trim: true)
    |> Enum.reduce(schema, fn key, here -> if is_map(here), do: Map.get(here, key) end)
  end

  defp value_at(data, path) do
    Enum.reduce(path, data, fn
      index, list when is_integer(index) and is_list(list) -> Enum.at(list, index)
      key, %{} = map -> Map.get(map, key)
      _key, _other -> nil
    end)
  end

  defp error(path, message), do: %{path: path, line: nil, message: message}
end

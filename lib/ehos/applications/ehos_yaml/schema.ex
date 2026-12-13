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

  # What failed inside a value is reported there; these report it again at every value around it,
  # and give no reason of their own.
  @enclosing [:properties, :items, :additionalProperties, :"$ref"]

  # Keywords whose values map names to schemas: under them, `not` is a name and no keyword.
  @schema_maps ~w(properties patternProperties $defs definitions dependentSchemas)
  # Keywords whose values list schemas: under them, a segment is an index.
  @schema_lists ~w(allOf anyOf oneOf prefixItems)
  # What a schema may say beside the one rule `forbidden/1` describes, and validates nothing.
  @annotations ~w(title description $comment examples)

  # Built with each pattern's `$` ending the text, as JSON Schema means it (#893).
  @spec build!(map()) :: JSV.Root.t()
  def build!(schema), do: schema |> Ehos.JsonSchema.ecma() |> JSV.build!()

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
          |> Stream.flat_map(&failures/1)
          |> take(Keyword.get(opts, :most))
          |> JSV.normalize_error()
          |> Map.fetch!(:details)
          |> Enum.flat_map(&reasons(&1, data, schema, words))
          |> Enum.uniq()

        {:error, reasons}
    end
  end

  # The failures that give a reason, each at its own place: what failed inside an `allOf` is kept in
  # it, as JSV keeps each branch it validates apart, and is taken out, so that only the failures
  # kept are formatted, however deep they are.
  defp failures(%JSV.Validator.Error{kind: kind}) when kind in @enclosing, do: []

  defp failures(%JSV.Validator.Error{kind: :allOf, args: args}),
    do:
      Stream.flat_map(args[:invalidated], fn {_index, branch} ->
        branch |> JSV.Validator.flat_errors() |> Stream.flat_map(&failures/1)
      end)

  # What failed in each branch of an `anyOf` or a `oneOf` is no reason of its own, which is said
  # of the value as a whole; JSV would format each, as many as the value holds wrong.
  defp failures(%JSV.Validator.Error{kind: kind, args: args} = error)
       when kind in [:anyOf, :oneOf],
       do: [%{error | args: Keyword.replace(args, :invalidated, [])}]

  defp failures(error), do: [error]

  defp take(failures, nil), do: Enum.to_list(failures)
  defp take(failures, most), do: Enum.take(failures, most)

  defp reasons(unit, data, schema, words) do
    path = Path.from_pointer(unit.instanceLocation, data)

    Enum.flat_map(unit.errors, fn
      # What a schema's `then` refuses is said by what failed inside it; the `if` that held is
      # listed with it, and failed nothing. An `allOf` that `failures/1` did not reach, as inside
      # a `then`, is said the same way.
      %{kind: kind, details: details} when kind in [:"if/then", :allOf] ->
        details
        |> Enum.reject(& &1.valid)
        |> Enum.flat_map(&reasons(&1, data, schema, words))

      %{kind: kind, message: message} ->
        location = location(kind, unit.schemaLocation)
        here = resolve(schema, location)
        own = Map.get(words, location)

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

  # When a value fails a schema's `not`, JSV reports every failure of that schema at the `not`'s
  # location, a `pattern` the value must match with the `not` it must not (#2248). Only the `not`'s
  # own failure is about the schema there; the others are about the schema that holds it. JSV
  # 0.26.2 sets the location of a subschema it validates and does not restore it when the
  # subschema ends.
  defp location(:not, location), do: location

  defp location(_kind, location) do
    segments = String.split(location, "/")

    if keyword_not?(tl(segments), :keyword),
      do: segments |> Enum.drop(-1) |> Enum.join("/"),
      else: location
  end

  # Whether the pointer's last segment is a `not` keyword, not a name that a map of schemas gives
  # (`#/properties/not`): read from the root, a segment after a keyword that maps names to schemas
  # is a name, one after a keyword that lists schemas is an index, and any other is a keyword.
  defp keyword_not?(["not"], :keyword), do: true
  defp keyword_not?([], _place), do: false
  defp keyword_not?([_last], _place), do: false

  defp keyword_not?([keyword | rest], :keyword) when keyword in @schema_maps,
    do: keyword_not?(rest, :name)

  defp keyword_not?([keyword | rest], :keyword) when keyword in @schema_lists,
    do: keyword_not?(rest, :index)

  defp keyword_not?([_segment | rest], _place), do: keyword_not?(rest, :keyword)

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
  # JSV names every pair of equal items, as many as the list holds (#2248).
  defp reason(:uniqueItems, _here, _message), do: "must not list one value twice"

  # At a `not`'s location, the schema there is what the value must not be: said in EHOS's words
  # when it holds one rule `forbidden/1` knows, and in JSV's otherwise.
  defp reason(:not, forbidden, message) do
    case forbidden(forbidden) do
      nil -> message
      ways -> "must not " <> Enum.join(ways, ", or ")
    end
  end

  defp reason(_kind, _here, message), do: message

  defp forbidden(%{} = schema) do
    case Map.drop(schema, @annotations) |> Map.to_list() do
      [rule] -> forbidden_by(rule)
      _none_or_several -> nil
    end
  end

  defp forbidden(_schema), do: nil

  defp forbidden_by({"const", value}) when is_binary(value), do: ["be #{value}"]

  defp forbidden_by({"enum", [_ | _] = values}) do
    if Enum.all?(values, &is_binary/1), do: ["be #{Enum.join(values, " or ")}"]
  end

  defp forbidden_by({"pattern", pattern}), do: ["match #{pattern}"]

  defp forbidden_by({"anyOf", [_ | _] = branches}) do
    ways = Enum.map(branches, &forbidden/1)
    if Enum.any?(ways, &is_nil/1), do: nil, else: Enum.concat(ways)
  end

  defp forbidden_by(_rule), do: nil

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
    |> Enum.reduce(schema, &step/2)
  end

  # A place in the schema, also inside a list such as an `allOf`'s, by its index.
  defp step(key, %{} = here), do: Map.get(here, key)

  defp step(key, here) when is_list(here) do
    case Integer.parse(key) do
      {index, ""} -> Enum.at(here, index)
      _other -> nil
    end
  end

  defp step(_key, _here), do: nil

  defp value_at(data, path) do
    Enum.reduce(path, data, fn
      index, list when is_integer(index) and is_list(list) -> Enum.at(list, index)
      key, %{} = map -> Map.get(map, key)
      _key, _other -> nil
    end)
  end

  defp error(path, message), do: %{path: path, line: nil, message: message}
end

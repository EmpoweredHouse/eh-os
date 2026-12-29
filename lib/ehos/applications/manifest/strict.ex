defmodule Ehos.Applications.Manifest.Strict do
  @moduledoc false
  # D-38: every field of an application manifest is known; any other is refused, by name.

  import Ecto.Changeset

  alias Ehos.Applications.EhosYaml

  # D-48: the longest a name in a manifest may be, or a part of one after its namespace: a DNS
  # label's length, as the application's name is one.
  @max_name 63

  @spec max_name() :: pos_integer()
  def max_name, do: @max_name

  # The longest a capability's or role's name under `application`'s namespace may be.
  @spec max_name(String.t()) :: pos_integer()
  def max_name(application), do: String.length(application) + 1 + @max_name

  # A wrong entry costs a changeset and its reasons, some 20 KB, before the reasons are cut to a
  # few: a 1 MiB document of `{}` took gigabytes (#61). So a list or an object longer than any an
  # application declares is refused by its length, and nothing in the document is cast. No field of
  # the schema nests deeper than @max_depth; what does is refused as invalid where it is cast.
  @max_entries 1000
  @max_principals 32
  @max_keys 32
  @max_depth 8

  @spec max_entries() :: pos_integer()
  def max_entries, do: @max_entries

  # The first such list or object, or nil. A key of the document can be as long as the document, so
  # the path to a value is kept as its parts, and is written, each key cut, for the one refused.
  @spec beyond_bounds(map(), [String.t()]) :: String.t() | nil
  def beyond_bounds(params, _fields) when map_size(params) > @max_keys,
    do: "the manifest has #{map_size(params)} fields; at most #{@max_keys} are accepted"

  def beyond_bounds(params, fields), do: Enum.find_value(fields, &beyond(params[&1], [&1]))

  defp beyond(_value, path) when length(path) > @max_depth, do: nil

  # A kind of principal, of which there are few, on each of up to a thousand capabilities.
  defp beyond(list, ["principals" | _] = path) when is_list(list),
    do: too_many(list, path, @max_principals)

  defp beyond(list, path) when is_list(list) do
    too_many(list, path, @max_entries) ||
      list
      |> Enum.with_index()
      |> Enum.find_value(fn {item, index} -> beyond(item, [index | path]) end)
  end

  defp beyond(map, path) when is_map(map) and map_size(map) > @max_keys,
    do: "#{written(path)}: has #{map_size(map)} fields; at most #{@max_keys} are accepted"

  defp beyond(map, path) when is_map(map),
    do: Enum.find_value(map, fn {key, value} -> beyond(value, [key | path]) end)

  defp beyond(_scalar, _path), do: nil

  defp too_many(list, path, max) do
    count = length(list)

    if count > max,
      do: "#{written(path)}: lists #{count} entries; at most #{max} are accepted"
  end

  defp written(path), do: path |> Enum.reverse() |> EhosYaml.Path.to_string()

  # D-38, D-48: an application's name is a DNS label that starts with a letter, and not the
  # platform's own namespace. Every version of the manifest has it.
  @spec validate_application(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def validate_application(changeset) do
    changeset
    |> validate_change(:application, fn :application, name ->
      cond do
        Ehos.Applications.name?(name) ->
          []

        # A name both badly formed and too long gets the one reason, that it is badly formed.
        Ehos.Cluster.application_name_shape?(name) and
            String.length(name) > Ehos.Cluster.max_application_name() ->
          [application: {"should be at most %{count} character(s)", too_long()}]

        true ->
          [application: "must be lowercase letters, digits and dashes, starting with a letter"]
      end
    end)
    |> validate_exclusion(:application, ["ehos"], message: "is the platform's own namespace")
  end

  # What validate_length/3 gives a string that is too long, so the error reads the same.
  defp too_long,
    do: [
      count: Ehos.Cluster.max_application_name(),
      validation: :length,
      kind: :max,
      type: :string
    ]

  # The application's name is every capability's and role's namespace, so it is only passed on
  # once it is valid; otherwise each capability would repeat the same error.
  @spec valid_application(Ecto.Changeset.t()) :: String.t() | nil
  def valid_application(changeset) do
    if field_valid?(changeset, :application), do: get_field(changeset, :application)
  end

  # The schema's declarations are an array of objects, and its engine and offers objects. Ecto also
  # takes an object whose keys are indexes for the array, and an empty list for the object, and it
  # raises on a list where one declaration should be. Each of those is made a value Ecto refuses as
  # invalid.
  @spec as_the_schema_has_them(map(), arrays: [String.t()], objects: [String.t()]) :: map()
  def as_the_schema_has_them(params, arrays: arrays, objects: objects) do
    Map.new(params, fn
      {field, items} = pair ->
        cond do
          field in arrays -> {field, array(items)}
          field in objects and is_list(items) -> {field, :invalid}
          true -> pair
        end
    end)
  end

  defp array(items) when is_list(items), do: Enum.map(items, &not_a_list/1)
  defp array(items) when is_map(items), do: :invalid
  defp array(items), do: items

  defp not_a_list(item) when is_list(item), do: nil
  defp not_a_list(item), do: item

  # No two declarations of `field` share a name.
  @spec validate_unique_names(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_unique_names(changeset, field) do
    names = changeset |> get_field(field) |> Enum.map(& &1.name) |> Enum.reject(&is_nil/1)

    for {name, count} <- Enum.frequencies(names), count > 1, reduce: changeset do
      changeset -> add_error(changeset, field, "lists #{name} twice")
    end
  end

  @spec field_valid?(Ecto.Changeset.t(), atom()) :: boolean()
  def field_valid?(changeset, field), do: not Keyword.has_key?(changeset.errors, field)

  # A key the schema does not have is refused on the declaration itself, under a key no field of a
  # manifest can be named, so that a publication's `fields` keep their own errors.
  # `Ehos.Applications.Manifest` says these on the declaration's own path.
  @unknown :__unknown__

  @spec refuse_unknown(Ecto.Changeset.t(), map(), [String.t()], String.t()) :: Ecto.Changeset.t()
  def refuse_unknown(changeset, params, known, schema) when is_map(params) do
    params
    |> Map.keys()
    |> Enum.reject(&(&1 in known))
    |> Enum.sort()
    |> Enum.reduce(changeset, fn key, changeset ->
      add_error(changeset, @unknown, "#{inspect(key)} is not a field of #{schema}")
    end)
  end

  # A list of declarations longer than `max` is refused by its length, and none of its entries is
  # cast: a 1 MiB document can hold tens of thousands of them.
  @spec cast_at_most(
          Ecto.Changeset.t(),
          map(),
          atom(),
          pos_integer(),
          String.t(),
          (Ecto.Changeset.t() -> Ecto.Changeset.t())
        ) :: Ecto.Changeset.t()
  def cast_at_most(changeset, params, field, max, what, cast) do
    case Map.get(params, Atom.to_string(field)) do
      list when is_list(list) and length(list) > max ->
        add_error(changeset, field, "lists #{length(list)} #{what}; at most #{max} are accepted")

      _within ->
        cast.(changeset)
    end
  end

  # D-41: the first manifest version that names the events an application publishes and
  # subscribes to.
  @events_from 10

  @spec events?(term()) :: boolean()
  def events?("ehos.manifest/v" <> number),
    do: number =~ ~r/\A[1-9][0-9]{0,3}\z/ and String.to_integer(number) >= @events_from

  def events?(_schema), do: false

  # An integration event's versioned name, as ehos_contract holds a `publish`'s: the publisher's
  # namespace, dotted snake_case segments, and `.v<n>`. The namespace is an application's name.
  @event_tail ~r/\A(\.[a-z][a-z0-9_]*)+\.v[1-9][0-9]*\z/
  @max_event_name 255

  @spec max_event_name() :: pos_integer()
  def max_event_name, do: @max_event_name

  # The namespace of an event's name: what comes before its first dot.
  @spec event_namespace(String.t()) :: String.t()
  def event_namespace(name), do: name |> String.split(".", parts: 2) |> hd()

  # `application` is the publisher a name must be under, or nil for a name of another application.
  @spec validate_event_name(Ecto.Changeset.t(), atom(), String.t() | nil) :: Ecto.Changeset.t()
  def validate_event_name(changeset, field, application) do
    changeset
    |> validate_length(field, max: @max_event_name)
    |> if_field_valid(field, fn changeset ->
      validate_change(changeset, field, fn ^field, name ->
        event_name_errors(field, name, application)
      end)
    end)
  end

  defp event_name_errors(field, name, application) do
    {namespace, tail} = split_event_name(name)

    cond do
      not Ehos.Applications.name?(namespace) or not Regex.match?(@event_tail, tail) ->
        [{field, "must be <application>.<name>.v<n>: lowercase segments, the last a version"}]

      is_binary(application) and namespace != application ->
        [{field, "must begin with #{application}.: an application publishes under its own name"}]

      # D-38: `ehos` is the platform's namespace, which no application has, so nothing publishes
      # under it.
      namespace == "ehos" ->
        [{field, "is under ehos, the platform's own namespace, which publishes no event"}]

      true ->
        []
    end
  end

  defp split_event_name(name) do
    case String.split(name, ".", parts: 2) do
      [namespace, rest] -> {namespace, "." <> rest}
      [namespace] -> {namespace, ""}
    end
  end

  # Ecto casts null into a list of strings as nil. It is refused once here, and the other checks
  # of the list look only at its strings.
  @spec refuse_null(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def refuse_null(changeset, field) do
    validate_change(changeset, field, fn ^field, values ->
      if nil in values, do: [{field, "must not contain null"}], else: []
    end)
  end

  @spec validate_unique(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_unique(changeset, field) do
    validate_change(changeset, field, fn ^field, values ->
      for {value, count} <- Enum.frequencies(values),
          is_binary(value) and count > 1,
          do: {field, "lists #{value} twice"}
    end)
  end

  @spec validate_each_format(Ecto.Changeset.t(), atom(), Regex.t(), String.t()) ::
          Ecto.Changeset.t()
  def validate_each_format(changeset, field, format, message) do
    validate_change(changeset, field, fn ^field, values ->
      for value <- values,
          is_binary(value) and not Regex.match?(format, value),
          do: {field, "#{value} #{message}"}
    end)
  end

  @spec validate_each_length(Ecto.Changeset.t(), atom(), String.t(), pos_integer()) ::
          Ecto.Changeset.t()
  def validate_each_length(changeset, field, what, max) do
    validate_change(changeset, field, fn ^field, values ->
      if Enum.any?(values, &(String.length(&1) > max)),
        do: [{field, "has #{what} longer than #{max} characters"}],
        else: []
    end)
  end

  # D-75: a manifest's label follows Ehos.Text's rule for a label.
  @spec validate_label(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def validate_label(changeset), do: Ehos.Text.validate_label(changeset, :label)

  @spec if_field_valid(Ecto.Changeset.t(), atom(), (Ecto.Changeset.t() -> Ecto.Changeset.t())) ::
          Ecto.Changeset.t()
  defdelegate if_field_valid(changeset, field, validate), to: Ehos.Text
end

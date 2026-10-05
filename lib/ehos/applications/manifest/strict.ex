defmodule Ehos.Applications.Manifest.Strict do
  @moduledoc false
  # D-38: every field of an application manifest is known; any other is refused, by name.

  import Ecto.Changeset

  # D-48: the longest a name in a manifest may be, or a part of one after its namespace: a DNS
  # label's length, as the application's name is one.
  @max_name 63

  @spec max_name() :: pos_integer()
  def max_name, do: @max_name

  # The longest a capability's or role's name under `application`'s namespace may be.
  @spec max_name(String.t()) :: pos_integer()
  def max_name(application), do: String.length(application) + 1 + @max_name

  # D-38, D-48: an application's name is a DNS label that starts with a letter, and not the
  # platform's own namespace. Every version of the manifest has it.
  @spec validate_application(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def validate_application(changeset) do
    changeset
    |> validate_format(:application, ~r/\A[a-z]([-a-z0-9]*[a-z0-9])?\z/,
      message: "must be lowercase letters, digits and dashes, starting with a letter"
    )
    |> if_field_valid(:application, &validate_length(&1, :application, max: @max_name))
    |> validate_exclusion(:application, ["ehos"], message: "is the platform's own namespace")
  end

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

  @spec refuse_unknown(Ecto.Changeset.t(), map(), [String.t()], String.t()) :: Ecto.Changeset.t()
  def refuse_unknown(changeset, params, known, schema) when is_map(params) do
    params
    |> Map.keys()
    |> Enum.reject(&(&1 in known))
    |> Enum.sort()
    |> Enum.reduce(changeset, fn key, changeset ->
      add_error(changeset, :fields, "#{inspect(key)} is not a field of #{schema}")
    end)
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

  # D-75: a label is what a person reads before granting authority, so it is one line of at most
  # 256 characters, counted as a person sees them, and at most 2048 bytes, since one character a
  # person sees can be built of any number of combining marks: eight bytes each, which a flag, an
  # emoji with a skin tone and the Indic scripts fit. It holds no control or format character, line
  # or paragraph separator or private-use code point: nothing that reorders, hides or joins the
  # text around it, or draws as whatever a font makes of it.
  @max_label 256
  @max_label_bytes 2048
  @label_characters ~r/\A[^\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}]*\z/u

  @spec validate_label(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def validate_label(changeset) do
    changeset
    |> validate_length(:label, max: @max_label_bytes, count: :bytes)
    |> if_field_valid(
      :label,
      &validate_format(&1, :label, @label_characters,
        message:
          "must hold no control, format or separator character, such as a line break or a " <>
            "direction mark, and no private-use one"
      )
    )
    |> if_field_valid(:label, &validate_length(&1, :label, max: @max_label))
  end

  # Runs `validate` only while `field` has no error, so a value gets one reason, not two.
  @spec if_field_valid(Ecto.Changeset.t(), atom(), (Ecto.Changeset.t() -> Ecto.Changeset.t())) ::
          Ecto.Changeset.t()
  def if_field_valid(changeset, field, validate) do
    if field_valid?(changeset, field), do: validate.(changeset), else: changeset
  end
end

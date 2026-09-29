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

  @spec field_valid?(Ecto.Changeset.t(), atom()) :: boolean()
  def field_valid?(changeset, field), do: not Keyword.has_key?(changeset.errors, field)

  @spec refuse_unknown(Ecto.Changeset.t(), map(), [String.t()]) :: Ecto.Changeset.t()
  def refuse_unknown(changeset, params, known) when is_map(params) do
    params
    |> Map.keys()
    |> Enum.reject(&(&1 in known))
    |> Enum.sort()
    |> Enum.reduce(changeset, fn key, changeset ->
      add_error(changeset, :fields, "#{inspect(key)} is not a field of ehos.manifest/v1")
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

  # Runs `validate` only while `field` has no error, so a value gets one reason, not two.
  @spec if_field_valid(Ecto.Changeset.t(), atom(), (Ecto.Changeset.t() -> Ecto.Changeset.t())) ::
          Ecto.Changeset.t()
  def if_field_valid(changeset, field, validate) do
    if field_valid?(changeset, field), do: validate.(changeset), else: changeset
  end
end
